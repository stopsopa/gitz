/**
 * A minimal ssh-agent client: list the keys (11) and sign (13). Used only for the password of
 * GITZ_ENV (crypto::env_password): the encryption library asks the agent itself for the files
 * of GITZ_LIST, but it has no function which gives a signature of something else.
 *
 *   SSH_AUTH_SOCK    the socket of the agent (Windows: the named pipe of OpenSSH when not set)
 *
 * The private key never leaves the agent: gitz sends what has to be signed and gets the
 * signature.
 */
use std::io::{Read, Write};

const REQUEST_IDENTITIES: u8 = 11;
const IDENTITIES_ANSWER: u8 = 12;
const SIGN_REQUEST: u8 = 13;
const SIGN_RESPONSE: u8 = 14;
// flag of a sign request: an ssh-rsa key signs with rsa-sha2-512
const RSA_SHA2_512: u32 = 4;
const MAX_REPLY: usize = 1_048_576;

// "string" of the ssh wire format: 4 bytes of length, then the bytes
pub fn wire(data: &[u8]) -> Vec<u8> {
    let mut out = (data.len() as u32).to_be_bytes().to_vec();
    out.extend_from_slice(data);
    out
}

// the "string" at `at` -> (the bytes, where the next one starts)
pub fn read_wire(data: &[u8], at: usize) -> Option<(&[u8], usize)> {
    let length = u32::from_be_bytes(data.get(at..at.checked_add(4)?)?.try_into().ok()?) as usize;
    let end = at.checked_add(4)?.checked_add(length)?;
    Some((data.get(at + 4..end)?, end))
}

fn socket() -> Result<String, String> {
    if let Some(path) = std::env::var_os("SSH_AUTH_SOCK").filter(|p| !p.is_empty()) {
        return Ok(path.to_string_lossy().into_owned());
    }
    if cfg!(windows) {
        return Ok(r"\\.\pipe\openssh-ssh-agent".to_string());
    }
    Err("ssh-agent not available: SSH_AUTH_SOCK is not set".to_string())
}

#[cfg(unix)]
fn connect(path: &str) -> std::io::Result<impl Read + Write> {
    std::os::unix::net::UnixStream::connect(path)
}

// The OpenSSH agent of Windows listens on a named pipe, which opens like a file.
#[cfg(not(unix))]
fn connect(path: &str) -> std::io::Result<impl Read + Write> {
    std::fs::OpenOptions::new().read(true).write(true).open(path)
}

// one request -> its reply (both framed with 4 bytes of length)
fn exchange(stream: &mut (impl Read + Write), body: &[u8]) -> Result<Vec<u8>, String> {
    stream.write_all(&wire(body)).and_then(|_| stream.flush()).map_err(|e| e.to_string())?;
    let mut head = [0u8; 4];
    stream.read_exact(&mut head).map_err(|e| e.to_string())?;
    let length = u32::from_be_bytes(head) as usize;
    if length > MAX_REPLY {
        return Err("oversized reply".to_string());
    }
    let mut reply = vec![0u8; length];
    stream.read_exact(&mut reply).map_err(|e| e.to_string())?;
    Ok(reply)
}

fn request(body: &[u8]) -> Result<Vec<u8>, String> {
    let path = socket()?;
    let fail = |why: String| format!("ssh-agent at {path}: {why}");
    let mut stream = connect(&path).map_err(|e| fail(e.to_string()))?;
    exchange(&mut stream, body).map_err(fail)
}

// the public key blobs of the answer to "list the keys"
fn identities(reply: &[u8]) -> Result<Vec<Vec<u8>>, String> {
    let truncated = || "ssh-agent sent a truncated reply".to_string();
    if reply.first() != Some(&IDENTITIES_ANSWER) || reply.len() < 5 {
        return Err("ssh-agent refused to list keys".to_string());
    }
    let count = u32::from_be_bytes([reply[1], reply[2], reply[3], reply[4]]);
    let mut keys = Vec::new();
    let mut at = 5;
    for _ in 0..count {
        let (blob, next) = read_wire(reply, at).ok_or_else(truncated)?;
        let (_comment, next) = read_wire(reply, next).ok_or_else(truncated)?;
        keys.push(blob.to_vec());
        at = next;
    }
    Ok(keys)
}

fn sign_request(blob: &[u8], data: &[u8], rsa: bool) -> Vec<u8> {
    let mut body = vec![SIGN_REQUEST];
    body.extend_from_slice(&wire(blob));
    body.extend_from_slice(&wire(data));
    body.extend_from_slice(&(if rsa { RSA_SHA2_512 } else { 0 }).to_be_bytes());
    body
}

/**
 * The signature of `data` made by the key of the agent which has this fingerprint (SHA256:...).
 * Returns (the key type, "string(algorithm) || string(signature)" as the agent gave it).
 * Err: no agent, the key is not loaded in it, the agent refused.
 */
pub fn sign(fingerprint: &str, data: &[u8]) -> Result<(String, Vec<u8>), String> {
    let blob = identities(&request(&[REQUEST_IDENTITIES])?)?
        .into_iter()
        .find(|blob| ssenc::ssh_fingerprint(blob) == fingerprint)
        .ok_or_else(|| format!("key {fingerprint} is not loaded in ssh-agent (check: ssh-add -l)"))?;
    let kind = ssenc::ssh_key_type(&blob).map_err(|e| e.message)?;
    let reply = request(&sign_request(&blob, data, kind == "ssh-rsa"))?;
    if reply.first() != Some(&SIGN_RESPONSE) {
        return Err(format!("ssh-agent could not sign with key {fingerprint}"));
    }
    let signature = read_wire(&reply, 1).ok_or_else(|| "ssh-agent sent a truncated reply".to_string())?.0;
    Ok((kind, signature.to_vec()))
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Fake {
        reply: std::io::Cursor<Vec<u8>>,
        sent: Vec<u8>,
    }
    impl Read for Fake {
        fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
            self.reply.read(buf)
        }
    }
    impl Write for Fake {
        fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
            self.sent.extend_from_slice(buf);
            Ok(buf.len())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    fn fake(reply: &[u8]) -> Fake {
        Fake { reply: std::io::Cursor::new(reply.to_vec()), sent: Vec::new() }
    }

    #[test]
    fn wire_strings() {
        let s = wire(b"abc");
        assert_eq!(s, [0, 0, 0, 3, b'a', b'b', b'c']);
        assert_eq!(read_wire(&s, 0), Some((&b"abc"[..], 7)));
        assert_eq!(read_wire(&s[..6], 0), None);
        assert_eq!(read_wire(&s, 5), None);
    }

    #[test]
    fn frames_requests_and_replies() {
        let mut f = fake(&[0, 0, 0, 2, 12, 9, 99]);
        assert_eq!(exchange(&mut f, &[11]).unwrap(), [12, 9]);
        assert_eq!(f.sent, [0, 0, 0, 1, 11]);
        assert!(exchange(&mut fake(&[0, 0, 0, 5, 1]), &[11]).is_err());
        assert_eq!(exchange(&mut fake(&[0, 0x10, 0, 1]), &[11]).unwrap_err(), "oversized reply");
    }

    #[test]
    fn parses_identity_lists() {
        let mut reply = vec![12, 0, 0, 0, 2];
        for (key, comment) in [(&b"key-one"[..], &b"a"[..]), (b"key-two", b"")] {
            reply.extend_from_slice(&wire(key));
            reply.extend_from_slice(&wire(comment));
        }
        assert_eq!(identities(&reply).unwrap(), vec![b"key-one".to_vec(), b"key-two".to_vec()]);
        assert!(identities(&reply[..reply.len() - 1]).is_err());
        assert!(identities(&[5]).is_err());
        assert!(identities(&[]).is_err());
    }

    #[test]
    fn sign_request_uses_sha512_flag_only_for_rsa() {
        assert_eq!(sign_request(b"k", b"x", true).last(), Some(&4));
        let body = sign_request(b"k", b"x", false);
        assert_eq!(body[0], 13);
        assert_eq!(&body[body.len() - 4..], [0, 0, 0, 0]);
    }
}
