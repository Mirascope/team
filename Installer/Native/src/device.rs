use super::*;
use idevice::{
    afc::{AfcClient, opcode::AfcFopenMode},
    installation_proxy::InstallationProxyClient,
    remote_pairing::{
        PairableHost, PairableHostInfo, RemotePairingClient, RpPairingFile, RpPairingSocket,
        connect_tls_psk_tunnel_native,
    },
    rsd::RsdHandshake,
    tcp::adapter::Adapter,
};
use std::{net::Ipv4Addr, time::Duration};
use tokio::{
    net::{TcpListener, TcpSocket, TcpStream},
    runtime::Builder,
    time::timeout,
};

fn execute<F: std::future::Future<Output = Result<String>>>(f: F) -> Result<String> {
    Builder::new_multi_thread()
        .worker_threads(2)
        .thread_stack_size(4 * 1024 * 1024)
        .enable_all()
        .build()?
        .block_on(async {
            timeout(Duration::from_secs(115), f)
                .await
                .context("Device operation timed out")?
        })
}
type Notify = extern "C" fn(*const c_char);
fn tell(cb: Notify, s: &str) {
    if let Ok(c) = CString::new(s) {
        cb(c.as_ptr())
    }
}

use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicU64, Ordering};
use tokio::task::JoinSet;

static CANCELLED: AtomicU64 = AtomicU64::new(0);

// Bonjour records are untrusted. Only use the advertised port on our own
// device, and still perform the full pairing handshake on every connection.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn team_matches_service(
    pair: *const u8,
    n: usize,
    identifier: *const c_char,
    tag: *const c_char,
) -> bool {
    if pair.is_null() || !(1..65536).contains(&n) {
        return false;
    }
    std::panic::catch_unwind(|| unsafe {
        let (Ok(file), Ok(id), Ok(auth)) = (
            RpPairingFile::from_bytes(std::slice::from_raw_parts(pair, n)),
            arg(identifier),
            arg(tag),
        ) else {
            return false;
        };
        file.alt_irk().is_some_and(|key| {
            !id.is_empty() && idevice::remote_pairing::PeerDevice::validate_auth_tag(key, id, auth)
        })
    })
    .unwrap_or(false)
}

#[unsafe(no_mangle)]
pub extern "C" fn team_cancel_pair(attempt: u64) {
    CANCELLED.store(attempt, Ordering::Release);
}

// Each listener is bound to an address owned by this phone. Bonjour can return
// IPv6 or localhost even when discovery initially ran on IPv4 Wi-Fi.
async fn local_client(listener: TcpListener) -> Result<TcpStream> {
    let local = listener.local_addr()?.ip();
    loop {
        let (socket, peer) = listener.accept().await?;
        if peer.ip() == local || peer.ip().is_loopback() {
            socket.set_nodelay(true)?;
            return Ok(socket);
        }
    }
}

async fn until_cancelled(attempt: u64) {
    while CANCELLED.load(Ordering::Acquire) != attempt {
        tokio::time::sleep(Duration::from_millis(150)).await;
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn team_pair(
    addresses: *const c_char,
    identifier: *const c_char,
    attempt: u64,
    notify: Notify,
    save: extern "C" fn(*const u8, usize) -> bool,
) -> *mut c_char {
    run(|| {
        let list = unsafe { arg(addresses)? };
        let identifier = unsafe { arg(identifier)? };
        let mut addresses = list
            .lines()
            .filter_map(|s| s.parse::<SocketAddr>().ok())
            .filter(|s| s.port() == 0 && !s.ip().is_unspecified() && !s.ip().is_multicast());
        let local = addresses.next().context("Connect to Wi-Fi first")?;
        ensure!(
            matches!(local.ip(),IpAddr::V4(ip) if !ip.is_loopback()),
            "Wi-Fi unavailable"
        );
        execute(async {
            let pairing = async {
                let listener = TcpListener::bind(local)
                    .await
                    .context("Could not listen on Wi-Fi")?;
                let port = listener.local_addr()?.port();
                let mut tasks = JoinSet::new();
                tasks.spawn(local_client(listener));
                for mut addr in addresses.take(24) {
                    addr.set_port(port);
                    if let Ok(other) = TcpListener::bind(addr).await {
                        tasks.spawn(local_client(other));
                    }
                }
                let mut file = RpPairingFile::generate(identifier);
                let mut info = PairableHostInfo::generate("MiraStore", "Mac17,7");
                info.identifier = file.identifier().to_owned();
                let mut txt = info
                    .mdns_txt_records(file.identifier())
                    .into_iter()
                    .map(|(k, v)| format!("{k}={v}"))
                    .collect::<Vec<_>>();
                txt.insert(0, file.identifier().to_owned());
                txt.insert(0, port.to_string());
                tell(notify, &txt.join("\n"));
                let stream = timeout(Duration::from_secs(55), tasks.join_next())
                    .await
                    .context("Settings did not connect. Check Local Network and retry pairing.")?
                    .context("No listener")???;
                tasks.abort_all();
                tell(notify, "connected");
                let mut host = PairableHost::new(RpPairingSocket::new_device(stream), info);
                {
                    let (tx, rx) = tokio::sync::oneshot::channel();
                    let session = host.accept(&mut file, |pin| async move {
                        tell(notify, &pin);
                        let _ = tx.send(());
                    });
                    tokio::pin!(session);
                    let result = tokio::select! {
                        result = &mut session => result,
                        _ = rx => timeout(Duration::from_secs(40), &mut session).await
                            .context("PIN confirmation expired. Start pairing again.")?,
                        _ = tokio::time::sleep(Duration::from_secs(12)) =>
                            anyhow::bail!("Settings connected but did not request a PIN. Reopen Developer Mode and retry."),
                    };
                    result.context("Apple pairing did not finish")?;
                }
                ensure!(
                    CANCELLED.load(Ordering::Acquire) != attempt,
                    "Pairing cancelled."
                );
                let data = zeroize::Zeroizing::new(file.to_bytes());
                ensure!(
                    save(data.as_ptr(), data.len()),
                    "Could not save this pairing in Keychain"
                );
                Ok::<_, anyhow::Error>(())
            };
            tokio::select! {
                biased;
                _ = until_cancelled(attempt) => anyhow::bail!("Pairing cancelled."),
                result = pairing => result?,
            }
            Ok("Paired on this iPhone".into())
        })
    })
}

#[derive(Clone, Copy)]
enum Route {
    Direct(Ipv4Addr),
    LocalTunnel,
}

impl Route {
    fn parse(address: &str) -> Result<Self> {
        if address.is_empty() {
            return Ok(Self::LocalTunnel);
        }
        let ip: Ipv4Addr = address.parse()?;
        ensure!(
            !ip.is_unspecified() && !ip.is_loopback() && !ip.is_multicast() && !ip.is_broadcast(),
            "Invalid Wi-Fi address"
        );
        Ok(Self::Direct(ip))
    }

    async fn open(self, port: u16) -> Result<TcpStream> {
        ensure!(port > 0, "Missing service port");
        let socket = TcpSocket::new_v4()?;
        let (peer, hint) = match self {
            Self::Direct(ip) => {
                // Require the destination to still be assigned to this device.
                socket
                    .bind((ip, 0).into())
                    .context("The Wi-Fi address changed")?;
                (ip, "Direct connection to this iPhone failed")
            }
            Self::LocalTunnel => (Ipv4Addr::new(10, 77, 0, 1), "Check the TeamLocal tunnel"),
        };
        timeout(Duration::from_secs(8), socket.connect((peer, port).into()))
            .await
            .context(hint)?
            .context(hint)
    }
}

async fn service(
    route: Route,
    port: u16,
    data: &[u8],
    id: &str,
    path: Option<&Path>,
    expected: &str,
    progress: Notify,
) -> Result<String> {
    tell(progress, "Connecting to pairing service");
    let mut pair = RpPairingFile::from_bytes(data)?;
    let stream = route.open(port).await.context("Pairing service")?;
    let mut rpc = RemotePairingClient::new(RpPairingSocket::new(stream), "MiraStore");
    let limit = Duration::from_secs(10);
    tell(progress, "Starting pairing handshake");
    timeout(limit, rpc.attempt_pair_verify())
        .await
        .context("Pairing service handshake timed out")?
        .context("Pairing service handshake")?;
    tell(progress, "Verifying saved pairing");
    timeout(limit, rpc.validate_pairing(&mut pair))
        .await
        .context("Pairing verification timed out")?
        .context("Pairing verification failed")?;
    tell(progress, "Requesting developer session");
    let port = timeout(limit, rpc.create_tcp_listener())
        .await
        .context("Request developer connection timed out")?
        .context("Request developer connection")?;
    tell(progress, "Connecting to developer service");
    let stream = route.open(port).await.context("Developer connection")?;
    tell(progress, "Authenticating developer session");
    let tunnel = timeout(
        limit,
        connect_tls_psk_tunnel_native(stream, rpc.encryption_key()),
    )
    .await
    .context("Secure developer session timed out")?
    .context("Secure developer session")?;
    let client = tunnel.info.client_address.parse()?;
    let server = tunnel.info.server_address.parse()?;
    let port = tunnel.info.server_rsd_port;
    let mtu = tunnel.info.mtu as usize;
    let mut adapter = Adapter::new(Box::new(tunnel.into_inner()), client, server);
    adapter.set_mss(mtu.clamp(576, 8192) - 60);
    let mut transport = adapter.to_async_handle();
    tell(progress, "Discovering developer services");
    let mut rsd = timeout(limit, async {
        RsdHandshake::new(transport.connect(port).await?).await
    })
    .await
    .context("Developer services timed out")?
    .context("Developer services")?;
    tell(progress, "Opening installation service");
    let mut installer: InstallationProxyClient = timeout(limit, rsd.connect(&mut transport))
        .await
        .context("App installation service timed out")?
        .context("App installation service")?;
    let label = if id.ends_with(".installer") {
        "MiraStore"
    } else {
        "Mirascope"
    };
    tell(progress, "Reading installed version");
    let apps = timeout(limit, installer.get_apps(None, Some(vec![id.to_owned()])))
        .await
        .context("Mirascope lookup timed out")?
        .context("Mirascope lookup")?;
    let app = apps
        .get(id)
        .and_then(Value::as_dictionary)
        .context("Original app is missing")?;
    let current = string(app, "CFBundleVersion")?;
    let Some(path) = path else {
        return Ok(format!("Connected. {label} build {current} is installed."));
    };
    ensure!(
        current != expected,
        "{label} build {current} is already installed. No update was performed."
    );
    ensure!(
        current.parse::<u32>()? < expected.parse::<u32>()?,
        "Choose a newer build"
    );
    tell(progress, "Opening app staging service");
    let mut afc: AfcClient = rsd
        .connect(&mut transport)
        .await
        .context("App staging service")?;
    let max = if id.starts_with("com.mirascope.team.duotest.") {
        480
    } else {
        20
    };
    ensure!(
        fs::metadata(path)?.len() <= max * 1024 * 1024,
        "Update too large"
    );
    let staging = format!(
        "PublicStaging/Team-{}.ipa",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)?
            .as_nanos()
    );
    if afc.get_file_info("PublicStaging").await.is_err() {
        afc.mk_dir("PublicStaging").await?
    }
    tell(progress, "Staging signed update");
    let transfer = async {
        let mut file = afc.open(&staging, AfcFopenMode::WrOnly).await?;
        let mut input = fs::File::open(path)?;
        let mut chunk = vec![0u8; 1024 * 1024];
        loop {
            let count = std::io::Read::read(&mut input, &mut chunk)?;
            if count == 0 {
                break;
            }
            file.write_entire(&chunk[..count]).await?;
        }
        file.close().await?;
        tell(progress, "Installing update");
        let mut options = Dictionary::new();
        options.insert("CFBundleIdentifier".into(), Value::String(id.to_owned()));
        installer
            .upgrade(&staging, Some(Value::Dictionary(options)))
            .await
            .context("App upgrade")?;
        tell(progress, "Verifying installed version");
        let after = installer.get_apps(None, Some(vec![id.to_owned()])).await?;
        let result = after
            .get(id)
            .and_then(Value::as_dictionary)
            .context("Could not verify the installed version")?;
        ensure!(
            string(result, "CFBundleVersion")? == expected,
            "Version check failed"
        );
        Ok(format!(
            "{label} build {expected} installed and verified. Open {label}."
        ))
    }
    .await;
    let _ = afc.remove(&staging).await;
    transfer
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn team_device(
    port: u16,
    pair: *const u8,
    n: usize,
    id: *const c_char,
    root: *const c_char,
    version: *const c_char,
    local_address: *const c_char,
    progress: Notify,
) -> *mut c_char {
    run(|| unsafe {
        ensure!(
            !pair.is_null() && (1..65536).contains(&n) && port > 0,
            "Missing pairing"
        );
        let path = if root.is_null() {
            None
        } else {
            Some(Path::new(arg(root)?).join("signed.ipa"))
        };
        let route = Route::parse(arg(local_address)?)?;
        let record = std::slice::from_raw_parts(pair, n);
        let bundle = arg(id)?;
        let expected = arg(version)?;
        // Construct and poll the device-service future on the same roomy stack.
        // iOS Swift concurrency workers have ~544 KiB. The scoped join keeps
        // all FFI borrows alive and returns before Swift releases its buffer.
        std::thread::scope(|scope| {
            std::thread::Builder::new()
                .name("team-device".into())
                .stack_size(8 * 1024 * 1024)
                .spawn_scoped(scope, move || {
                    execute(service(
                        route,
                        port,
                        record,
                        bundle,
                        path.as_deref(),
                        expected,
                        progress,
                    ))
                })?
                .join()
                .map_err(|_| anyhow::anyhow!("Device service worker stopped"))?
        })
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn discovery_requires_the_saved_peer() {
        let mut file = RpPairingFile::generate("Test host");
        let info = PairableHostInfo::default();
        let txt = info.mdns_txt_records("local-device");
        let tag =
            CString::new(txt.iter().find(|(k, _)| k == "authTag").unwrap().1.as_str()).unwrap();
        let matches = |record: Vec<u8>, id: &CStr| unsafe {
            team_matches_service(record.as_ptr(), record.len(), id.as_ptr(), tag.as_ptr())
        };
        assert!(!matches(file.to_bytes(), c"local-device"));
        file.alt_irk = Some(info.alt_irk.to_vec());
        assert!(matches(file.to_bytes(), c"local-device"));
        assert!(!matches(file.to_bytes(), c"different-device"));
        assert!(!matches(vec![], c"local-device"));
    }

    #[test]
    fn pairing_can_be_cancelled_while_waiting() -> Result<()> {
        execute(async {
            let token = 12345678;
            assert!(
                timeout(Duration::from_millis(10), until_cancelled(token))
                    .await
                    .is_err()
            );
            team_cancel_pair(token);
            timeout(Duration::from_millis(500), until_cancelled(token)).await?;
            Ok("ok".into())
        })?;
        Ok(())
    }

    #[test]
    fn local_pin_exchange_rejects_incomplete_device_identity() -> Result<()> {
        use idevice::remote_pairing::RpPairingSocketProvider;
        use std::collections::BTreeMap;
        execute(async {
            let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await?;
            let target = listener.local_addr()?;
            let (send, receive) = tokio::sync::watch::channel(String::new());
            let host = async move {
                let stream = local_client(listener).await?;
                let mut record = RpPairingFile::generate("fixture-installer");
                let mut info = PairableHostInfo::generate("MiraStore", "Mac17,7");
                info.identifier = record.identifier().into();
                let mut host = PairableHost::new(RpPairingSocket::new_device(stream), info);
                // idevice's generic computer client omits the device UDID in
                // its identity. It can exercise the PIN exchange, but it must
                // never yield a usable device record.
                let error = host
                    .accept(&mut record, |code| async move {
                        assert!(code.len() == 6 && code.bytes().all(|x| x.is_ascii_digit()));
                        let _ = send.send(code);
                    })
                    .await
                    .expect_err("A computer fixture is not an iPhone");
                ensure!(
                    error.to_string().contains("remotepairing_udid"),
                    "unexpected rejection stage"
                );
                ensure!(record.alt_irk.is_none(), "invalid identity was saved");
                Ok::<_, anyhow::Error>(())
            };
            let device = async move {
                let mut socket = RpPairingSocket::new(TcpStream::connect(target).await?);
                let handshake = BTreeMap::from([(
                    "request",
                    BTreeMap::from([(
                        "_0",
                        BTreeMap::from([(
                            "handshake",
                            BTreeMap::from([("_0", BTreeMap::from([("wireProtocolVersion", 26)]))]),
                        )]),
                    )]),
                )]);
                socket.send_plain(handshake, 0).await?;
                socket.recv_plain().await?;
                let mut client = RemotePairingClient::new(socket, "test-phone");
                let mut record = RpPairingFile::generate("fixture-phone");
                let result = client
                    .pair(&mut record, || {
                        let mut rx = receive.clone();
                        async move { rx.wait_for(|value| value.len() == 6).await.unwrap().clone() }
                    })
                    .await;
                ensure!(
                    result.is_err() && receive.borrow().len() == 6,
                    "expected rejection after PIN"
                );
                Ok::<_, anyhow::Error>(())
            };
            timeout(Duration::from_secs(8), async {
                tokio::try_join!(host, device)
            })
            .await??;
            Ok("ok".into())
        })?;
        Ok(())
    }

    #[test]
    fn only_explicit_tunnel_uses_virtual_peer() {
        assert!(matches!(Route::parse(""), Ok(Route::LocalTunnel)));
        assert!(matches!(Route::parse("192.168.2.8"), Ok(Route::Direct(_))));
        for invalid in [
            "localhost",
            "0.0.0.0",
            "127.0.0.1",
            "255.255.255.255",
            "224.0.0.1",
        ] {
            assert!(Route::parse(invalid).is_err());
        }
    }

    #[test]
    fn direct_socket_stays_on_host() -> Result<()> {
        execute(async {
            let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).await?;
            // A synthetic loopback address exercises the socket without any LAN traffic.
            let route = Route::Direct(Ipv4Addr::LOCALHOST);
            let stream = route.open(listener.local_addr()?.port()).await?;
            let (_, remote) = listener.accept().await?;
            assert_eq!(remote, stream.local_addr()?);
            assert_eq!(stream.peer_addr()?.ip(), remote.ip());
            assert!(route.open(0).await.is_err());
            Ok("ok".into())
        })?;
        Ok(())
    }
}
