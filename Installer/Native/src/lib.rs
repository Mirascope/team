// Private Team updater. No generic signer, arbitrary bundle IDs, or remote downloads.
use anyhow::{Context, Result, ensure};
use apple_codesign_quick::{
    BundleSigningSettings, ProvisioningProfile, RustCryptoCmsSigner, sign_bundle,
};
use plist::{Dictionary, Value};
use std::{
    ffi::{CStr, CString, c_char},
    fs,
    io::{Cursor, Read},
    path::Path,
};
use zip::{ZipArchive, ZipWriter, write::SimpleFileOptions};

fn string<'a>(d: &'a Dictionary, key: &str) -> Result<&'a str> {
    d.get(key)
        .and_then(Value::as_string)
        .with_context(|| format!("Missing {key}"))
}

fn entry(zip: &mut ZipArchive<fs::File>, name: &str, limit: u64) -> Result<Vec<u8>> {
    let mut member = zip.by_name(name)?;
    ensure!(
        member.is_file() && member.size() <= limit && !member.is_symlink(),
        "Invalid IPA member"
    );
    let mut data = vec![];
    (&mut member).take(limit + 1).read_to_end(&mut data)?;
    ensure!(data.len() as u64 == member.size(), "Incomplete IPA member");
    Ok(data)
}

const BRAND: [&str; 3] = [
    "Assets.car",
    "AppIcon60x60@2x.png",
    "AppIcon76x76@2x~ipad.png",
];

fn unpack(root: &Path, expected: &str) -> Result<String> {
    let mut zip = ZipArchive::new(fs::File::open(root.join("input.ipa"))?)?;
    // Retain support for the original two-file archives from the standalone builder.
    let branded = zip.len() == 2 + BRAND.len();
    ensure!(
        branded || zip.len() == 2,
        "Unexpected Mirascope package contents"
    );
    let info = entry(&mut zip, "Payload/Team.app/Info.plist", 16384)?;
    let binary = entry(&mut zip, "Payload/Team.app/Team", 16 * 1024 * 1024)?;
    ensure!(
        binary.starts_with(&[0xcf, 0xfa, 0xed, 0xfe, 12, 0, 0, 1])
            && binary.get(12..16) == Some(&[2, 0, 0, 0]),
        "Expected a native arm64 executable"
    );
    let p = Value::from_reader(Cursor::new(&info))?
        .into_dictionary()
        .context("Invalid Info.plist")?;
    ensure!(
        string(&p, "CFBundleIdentifier")? == expected
            && string(&p, "CFBundleExecutable")? == "Team"
            && string(&p, "CFBundlePackageType")? == "APPL",
        "This update belongs to another app"
    );
    let version: u8 = string(&p, "CFBundleVersion")?.parse()?;
    ensure!((3..=26).contains(&version), "Use revision C or later");
    let app = root.join("Team.app");
    fs::create_dir(&app)?;
    fs::write(app.join("Info.plist"), info)?;
    fs::write(app.join("Team"), binary)?;
    if branded {
        for name in BRAND {
            let bytes = entry(
                &mut zip,
                &format!("Payload/Team.app/{name}"),
                if name == "Assets.car" {
                    8 * 1024 * 1024
                } else {
                    256 * 1024
                },
            )?;
            fs::write(app.join(name), bytes)?;
        }
    }
    Ok(version.to_string())
}

// Only the private developer targets call this path, and only for the
// compiler output whose digest they just computed. The file list comes
// from the installed (signed) host, never from the candidate archive.
const ENGINE: &str = "Frameworks/libXToolCompilerEngine.dylib";
fn private_files(host: &Path, expected: &str) -> Result<Vec<String>> {
    let info = Value::from_file(host.join("Info.plist"))?;
    let id = string(
        info.as_dictionary().context("Missing host")?,
        "CFBundleIdentifier",
    )?;
    let (prefix, source) = id.rsplit_once('.').context("Invalid host")?;
    let suffix = match source {
        "experiment" => "installer",
        "installer" => "experiment",
        _ => anyhow::bail!("Unknown developer host"),
    };
    ensure!(
        prefix.starts_with("com.mirascope.team.duotest.")
            && expected == format!("{prefix}.{suffix}"),
        "Wrong companion"
    );
    let manifest = Value::from_file(host.join("Kit.plist"))?;
    let common = manifest
        .as_dictionary()
        .and_then(|d| d.get("resources"))
        .and_then(Value::as_array)
        .context("Missing private resources")?;
    let mut names = vec![ENGINE.to_owned()];
    names.extend(BRAND.map(String::from));
    for item in common {
        let file = item.as_string().context("Bad resource")?;
        ensure!(
            !file.is_empty()
                && !file.starts_with('.')
                && file
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b".-_~@".contains(&b))
                && !matches!(
                    file,
                    "Team" | "Installer" | "Info.plist" | "embedded.mobileprovision"
                )
                && !names.iter().any(|n| n.eq_ignore_ascii_case(file)),
            "Invalid developer file"
        );
        names.push(file.to_owned());
    }
    Ok(names)
}
fn product(id: &str) -> &'static str {
    if id.ends_with(".installer") {
        "Installer"
    } else {
        "Team"
    }
}
fn unpack_private(root: &Path, expected: &str, host: &Path) -> Result<String> {
    let names = private_files(host, expected)?;
    let name = product(expected);
    let mut zip = ZipArchive::new(fs::File::open(root.join("input.ipa"))?)?;
    ensure!(
        zip.len() == names.len() + 2,
        "Unexpected private package contents"
    );
    let prefix = format!("Payload/{name}.app/");
    let info = entry(&mut zip, &format!("{prefix}Info.plist"), 32768)?;
    let plist = Value::from_reader(Cursor::new(&info))?;
    let p = plist.as_dictionary().context("Invalid app info")?;
    ensure!(
        string(p, "CFBundleIdentifier")? == expected
            && string(p, "CFBundleExecutable")? == name
            && string(p, "CFBundlePackageType")? == "APPL",
        "Wrong developer app"
    );
    let version = string(p, "CFBundleVersion")?.parse::<u32>()?;
    ensure!((2..=99999999).contains(&version), "Invalid revision");
    let binary = entry(&mut zip, &format!("{prefix}{name}"), 48 * 1024 * 1024)?;
    ensure!(
        binary.starts_with(&[0xcf, 0xfa, 0xed, 0xfe, 12, 0, 0, 1])
            && binary.get(12..16) == Some(&[2, 0, 0, 0]),
        "Expected arm64 executable"
    );
    let app = root.join(format!("{name}.app"));
    fs::create_dir(&app)?;
    fs::create_dir(app.join("Frameworks"))?;
    fs::write(app.join("Info.plist"), info)?;
    fs::write(app.join(name), binary)?;
    for file in names {
        let mut z = zip.by_name(&format!("{prefix}{file}"))?;
        let limit = if file.ends_with(".source") {
            10 * 1024 * 1024
        } else if BRAND.contains(&file.as_str()) {
            8 * 1024 * 1024
        } else {
            fs::metadata(host.join(&file))?.len()
        };
        ensure!(
            z.is_file() && !z.is_symlink() && z.size() <= limit,
            "Invalid {file}"
        );
        let mut out = fs::File::create_new(app.join(&file))?;
        let count = std::io::copy(&mut (&mut z).take(limit + 1), &mut out)?;
        ensure!(count == z.size(), "Truncated {file}");
    }
    Ok(version.to_string())
}

fn sign(root: &Path, resources: &Path, key: &[u8], expected: &str, team: &str) -> Result<()> {
    let name = product(expected);
    let mobile = fs::read(resources.join(format!("{name}.profile")))?;
    let cert = fs::read(resources.join("Team.cer"))?;
    let issuer = fs::read(resources.join("Issuer.cer"))?;
    let profile = ProvisioningProfile::parse(&mobile)?;
    let exact = format!("{team}.{expected}");
    let allowed = string(profile.entitlements(), "application-identifier")?;
    let app = root.join(format!("{name}.app"));
    let info = Value::from_file(app.join("Info.plist"))?;
    ensure!(
        profile.team_id() == team
            && string(
                profile.entitlements(),
                "com.apple.developer.team-identifier"
            )? == team
            && profile
                .entitlements()
                .get("get-task-allow")
                .and_then(Value::as_boolean)
                == Some(true)
            && (allowed == exact || allowed == format!("{team}.*"))
            && !expected.contains('*')
            && string(
                info.as_dictionary().context("Missing app info")?,
                "CFBundleIdentifier"
            )? == expected,
        "Profile and Team app do not match"
    );
    let expires: std::time::SystemTime = profile
        .plist()
        .get("ExpirationDate")
        .and_then(Value::as_date)
        .context("Missing expiry")?
        .into();
    ensure!(
        expires > std::time::SystemTime::now(),
        "Development profile expired. Renew before installing."
    );
    ensure!(
        profile
            .plist()
            .get("DeveloperCertificates")
            .and_then(Value::as_array)
            .is_some_and(|cs| cs.iter().any(|c| c.as_data() == Some(cert.as_slice()))),
        "Unexpected developer certificate"
    );
    let signer = RustCryptoCmsSigner::from_der(key, &cert, [issuer.as_slice()])?;
    let mut entitlements = Dictionary::new();
    // A wildcard profile authorizes the original app, but the executable
    // always receives the exact identifier of the verified Team target.
    entitlements.insert("application-identifier".into(), Value::String(exact));
    for name in ["com.apple.developer.team-identifier", "get-task-allow"] {
        entitlements.insert(
            name.into(),
            profile
                .entitlements()
                .get(name)
                .context("Missing development entitlement")?
                .clone(),
        );
    }
    let mut settings = BundleSigningSettings::new(team, entitlements, Some(&signer));
    settings.embedded_mobileprovision = Some(&mobile);
    let private = app.join("Kit.plist").exists();
    ensure!(
        private || name == "Team",
        "MiraStore requires a full developer build"
    );
    let mut files = vec![
        name.to_owned(),
        "Info.plist".into(),
        "embedded.mobileprovision".into(),
        "_CodeSignature/CodeResources".into(),
    ];
    if private {
        files.extend(private_files(resources, expected)?);
    } else if app.join("Assets.car").exists() {
        files.extend(BRAND.map(String::from));
    }
    sign_bundle(&app, &settings)?;
    let mut zip = ZipWriter::new(fs::File::create(root.join("signed.ipa"))?);
    for file in files {
        let options =
            SimpleFileOptions::default().unix_permissions(if file == name || file == ENGINE {
                0o755
            } else {
                0o644
            });
        zip.start_file(format!("Payload/{name}.app/{file}"), options)?;
        std::io::copy(&mut fs::File::open(app.join(file))?, &mut zip)?;
    }
    zip.finish()?;
    Ok(())
}

fn run(f: impl FnOnce() -> Result<String>) -> *mut c_char {
    let text = std::panic::catch_unwind(std::panic::AssertUnwindSafe(f))
        .unwrap_or_else(|_| Err(anyhow::anyhow!("Native operation stopped")))
        .unwrap_or_else(|e| format!("Error: {e:#}"));
    CString::new(text.replace('\0', "")).unwrap().into_raw()
}
unsafe fn arg<'a>(s: *const c_char) -> Result<&'a str> {
    ensure!(!s.is_null(), "Missing argument");
    Ok(unsafe { CStr::from_ptr(s) }.to_str()?)
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn team_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) })
    }
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn team_profile_metadata(data: *const u8, size: usize) -> *mut c_char {
    run(|| unsafe {
        ensure!(
            !data.is_null() && (1..=2_097_152).contains(&size),
            "Invalid profile size"
        );
        // This is only a parser. The OS checks the Apple CMS at installation.
        let profile = ProvisioningProfile::parse(std::slice::from_raw_parts(data, size))?;
        let mut xml = Vec::new();
        plist::to_writer_xml(&mut xml, profile.plist())?;
        Ok(String::from_utf8(xml)?)
    })
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn team_prepare(root: *const c_char, id: *const c_char) -> *mut c_char {
    run(|| unsafe { unpack(Path::new(arg(root)?), arg(id)?) })
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn team_prepare_private(
    root: *const c_char,
    id: *const c_char,
    host: *const c_char,
) -> *mut c_char {
    run(|| unsafe { unpack_private(Path::new(arg(root)?), arg(id)?, Path::new(arg(host)?)) })
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn team_sign(
    root: *const c_char,
    res: *const c_char,
    key: *const u8,
    n: usize,
    id: *const c_char,
    team: *const c_char,
) -> *mut c_char {
    run(|| unsafe {
        ensure!(
            !key.is_null() && (512..=8192).contains(&n),
            "No signing key"
        );
        sign(
            Path::new(arg(root)?),
            Path::new(arg(res)?),
            std::slice::from_raw_parts(key, n),
            arg(id)?,
            arg(team)?,
        )?;
        Ok("Signed".into())
    })
}

mod device;
mod loopback;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enrollment_rejects_invalid_profiles() {
        for data in [b"".as_slice(), b"<plist><dict/></plist>".as_slice()] {
            let result =
                unsafe { CString::from_raw(team_profile_metadata(data.as_ptr(), data.len())) };
            assert!(result.as_bytes().starts_with(b"Error: "));
        }
    }
    #[test]
    fn private_update() -> Result<()> {
        let Some(dir) = std::env::var_os("COMPANION_FIXTURE") else {
            return Ok(());
        };
        let root = Path::new(&dir);
        let expected = std::env::var("COMPANION_TARGET")?;
        let host = Path::new(&std::env::var_os("COMPANION_HOST").unwrap()).to_owned();
        let host_id = Value::from_file(host.join("Info.plist"))?;
        assert!(
            unpack_private(
                root,
                string(host_id.as_dictionary().unwrap(), "CFBundleIdentifier")?,
                &host
            )
            .is_err()
        );
        assert!(unpack_private(root, "com.example.unrelated", &host).is_err());
        assert_eq!(unpack_private(root, &expected, &host)?, "15");
        let key = zeroize::Zeroizing::new(fs::read(root.join("test.der"))?);
        sign(root, root, &key, &expected, "TESTSIGN01")?;
        let result = ZipArchive::new(fs::File::open(root.join("signed.ipa"))?)?;
        let source = ZipArchive::new(fs::File::open(root.join("input.ipa"))?)?;
        assert_eq!(result.len(), source.len() + 2);
        Ok(())
    }
    #[test]
    fn sample_update() -> Result<()> {
        let Some(dir) = std::env::var_os("TEAM_SIGN_FIXTURE") else {
            return Ok(());
        };
        let dir = Path::new(&dir);
        assert!(unpack(dir, "com.example.unrelated").is_err());
        let id = "com.example.team.experiment";
        let input = fs::read(dir.join("Team.profile"))?;
        let metadata =
            unsafe { CString::from_raw(team_profile_metadata(input.as_ptr(), input.len())) };
        let decoded = Value::from_reader_xml(metadata.as_bytes())?;
        assert_eq!(
            decoded.as_dictionary().unwrap()["TeamIdentifier"]
                .as_array()
                .unwrap()[0]
                .as_string(),
            Some("TESTSIGN01")
        );
        assert_eq!(unpack(dir, id)?, "3");
        let key = zeroize::Zeroizing::new(fs::read(dir.join("test.der"))?);
        assert!(sign(dir, dir, &key, "com.example.other", "TESTSIGN01").is_err());
        sign(dir, dir, &key, id, "TESTSIGN01")?;
        let result = ZipArchive::new(fs::File::open(dir.join("signed.ipa"))?)?;
        let mut source = ZipArchive::new(fs::File::open(dir.join("input.ipa"))?)?;
        assert_eq!(result.len(), source.len() + 2);
        if source.len() > 2 {
            let mut result = result;
            for name in BRAND {
                let path = format!("Payload/Team.app/{name}");
                assert_eq!(
                    entry(&mut result, &path, 8 * 1024 * 1024)?,
                    entry(&mut source, &path, 8 * 1024 * 1024)?
                );
            }
        }
        Ok(())
    }
}
