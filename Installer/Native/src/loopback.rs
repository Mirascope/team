// WireGuard listens only on localhost. The configuration routes one /32.
// Reflect TCP packets between the tunnel's two fixed addresses; no forwarding.
use super::*;
use boringtun::{
    noise::{Tunn, TunnResult},
    x25519,
};
use std::{
    net::{Ipv4Addr, UdpSocket},
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};
static ACTIVE: AtomicBool = AtomicBool::new(false);

fn reflect(packet: &mut [u8]) -> bool {
    if packet.len() < 40
        || packet[0] != 0x45
        || packet[9] != 6
        || packet[12..16] != [10, 77, 0, 2]
        || packet[16..20] != [10, 77, 0, 1]
    {
        return false;
    }
    // Exchanging both endpoints preserves IPv4 and TCP checksums.
    packet.swap(15, 19);
    true
}

#[unsafe(no_mangle)]
pub extern "C" fn team_stop() {
    ACTIVE.store(false, Ordering::SeqCst)
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn team_loopback(secret: *const u8, public: *const u8) -> *mut c_char {
    run(|| unsafe {
        ensure!(
            !secret.is_null() && !public.is_null(),
            "Missing tunnel keys"
        );
        let socket = UdpSocket::bind((Ipv4Addr::LOCALHOST, 52183))?;
        socket.set_read_timeout(Some(Duration::from_millis(300)))?;
        let mut tunnel = Tunn::new(
            x25519::StaticSecret::from(*secret.cast::<[u8; 32]>()),
            x25519::PublicKey::from(*public.cast::<[u8; 32]>()),
            None,
            None,
            1,
            None,
        );
        ACTIVE.store(true, Ordering::SeqCst);
        let (mut input, mut inner, mut output) = ([0; 8192], [0; 8192], [0; 8192]);
        while ACTIVE.load(Ordering::SeqCst) {
            let (size, src) = match socket.recv_from(&mut input) {
                Ok(v) => v,
                Err(e)
                    if matches!(
                        e.kind(),
                        std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
                    ) =>
                {
                    continue;
                }
                Err(e) => return Err(e.into()),
            };
            if !src.ip().is_loopback() {
                continue;
            }
            let mut bytes = &input[..size];
            loop {
                match tunnel.decapsulate(Some(src.ip()), bytes, &mut inner) {
                    TunnResult::WriteToNetwork(out) => {
                        socket.send_to(out, src)?;
                        bytes = &[]
                    }
                    TunnResult::WriteToTunnelV4(p, _) => {
                        if reflect(p) {
                            if let TunnResult::WriteToNetwork(out) =
                                tunnel.encapsulate(p, &mut output)
                            {
                                socket.send_to(out, src)?;
                            }
                        }
                        break;
                    }
                    _ => break,
                }
            }
        }
        Ok("Stopped".into())
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packet() -> [u8; 40] {
        let mut p = [0; 40];
        p[0] = 0x45;
        p[3] = 40;
        p[9] = 6;
        p[12..20].copy_from_slice(&[10, 77, 0, 2, 10, 77, 0, 1]);
        p
    }

    #[test]
    fn one_address_only() {
        let mut p = packet();
        assert!(reflect(&mut p));
        assert_eq!(&p[12..20], &[10, 77, 0, 1, 10, 77, 0, 2]);
        assert!(!reflect(&mut p));
        for (i, v) in [(0, 0x60), (9, 17), (12, 192), (16, 172), (19, 3)] {
            let mut wrong = packet();
            wrong[i] = v;
            let original = wrong;
            assert!(!reflect(&mut wrong));
            assert_eq!(wrong, original);
        }
        assert!(!reflect(&mut [0; 8]));
    }

    #[test]
    fn local_encrypted_roundtrip() {
        // Two transient in-process peers, no sockets or VPN configuration.
        let secret_a = x25519::StaticSecret::from([1; 32]);
        let secret_b = x25519::StaticSecret::from([2; 32]);
        let public_a = x25519::PublicKey::from(&secret_a);
        let public_b = x25519::PublicKey::from(&secret_b);
        let mut a = Tunn::new(secret_a, public_b, None, None, 1, None);
        let mut b = Tunn::new(secret_b, public_a, None, None, 2, None);
        let mut tmp = [0; 4096];
        let mut tmp2 = [0; 4096];
        let mut tmp3 = [0; 4096];
        let TunnResult::WriteToNetwork(req) = a.encapsulate(&packet(), &mut tmp) else {
            panic!("handshake")
        };
        let TunnResult::WriteToNetwork(resp) = b.decapsulate(None, req, &mut tmp2) else {
            panic!("response")
        };
        let TunnResult::WriteToNetwork(confirm) = a.decapsulate(None, resp, &mut tmp) else {
            panic!("confirmation")
        };
        let _ = b.decapsulate(None, confirm, &mut tmp2);
        let TunnResult::WriteToNetwork(payload) = a.decapsulate(None, &[], &mut tmp) else {
            panic!("queued packet")
        };
        let TunnResult::WriteToTunnelV4(local, _) = b.decapsulate(None, payload, &mut tmp2) else {
            panic!("request")
        };
        assert!(reflect(local));
        let TunnResult::WriteToNetwork(reply) = b.encapsulate(local, &mut tmp3) else {
            panic!("reply")
        };
        let TunnResult::WriteToTunnelV4(response, _) = a.decapsulate(None, reply, &mut tmp) else {
            panic!("response")
        };
        assert_eq!(response, local);
    }
}
