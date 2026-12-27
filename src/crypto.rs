/**
 * The encryption: everything goes through the library of https://github.com/stopsopa/encrypt
 * (crate "ssenc", format ssenc1), compiled into this binary.
 *
 *   GITZ_SSH_KEY    which key, one of:
 *                     - the path of the private key file          ~/.ssh/gitz
 *                     - the path of the public key file           ~/.ssh/gitz.pub
 *                     - the fingerprint of the key                SHA256:...
 *                   Whichever form: it only NAMES the key. The key has to be loaded in the
 *                   ssh-agent (SSH_AUTH_SOCK): the library asks the agent for a signature.
 *                   A private key file is never used to sign and its passphrase is never
 *                   needed: only its public part is read (from the file next to it with
 *                   ".pub", else from the header of the private key file, which is not
 *                   encrypted).
 *
 * An encrypted file is recognized without any key: it is a text which starts with the line
 * "#ssenc1 ..." followed by "#slot ..." lines (one for each key which opens it).
 */
use std::fs;

use ssenc::{EncryptOptions, ErrorKind, InspectResult, Key, Mode, RekeyOptions, SlotInfo};

use crate::util::{env, expand_tilde};

pub const ENV_KEY: &str = "GITZ_SSH_KEY";
const MAGIC: &[u8] = b"#ssenc1 ";

#[derive(Clone)]
pub struct KeyRef {
    pub key: Key,
    // SHA256:...
    pub fingerprint: String,
    // the key file as it was given (private or public), None when the key was given as a fingerprint
    pub file: Option<String>,
    // the path of the private key file, when it is known: what "ssh-add" needs
    pub private: Option<String>,
    // where it came from, for messages: "GITZ_SSH_KEY" or "<new key>"
    pub name: String,
}

impl KeyRef {
    // how to load this key into the agent
    pub fn ssh_add(&self) -> String {
        match (&self.private, &self.file) {
            (Some(private), _) => format!("ssh-add \"{private}\""),
            (None, Some(_)) => "ssh-add <the private key of that public key>".to_string(),
            (None, None) => "ssh-add <the private key with that fingerprint>".to_string(),
        }
    }

    // the command which prints the fingerprint of this key, to compare with "gitz status"
    pub fn fingerprint_command(&self) -> String {
        match &self.file {
            Some(file) => format!("ssh-keygen -lf \"{file}\" | cut -d \" \" -f 2"),
            None => "ssh-add -l".to_string(),
        }
    }
}

// standard base64 (the body of a key file), white space skipped. None: not base64
fn base64_decode(text: &str) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    let mut buffer: u32 = 0;
    let mut bits = 0;
    for c in text.bytes() {
        let value = match c {
            b'A'..=b'Z' => c - b'A',
            b'a'..=b'z' => c - b'a' + 26,
            b'0'..=b'9' => c - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' | b' ' | b'\t' | b'\r' | b'\n' => continue,
            _ => return None,
        };
        buffer = (buffer << 6) | value as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((buffer >> bits) as u8);
            buffer &= (1 << bits) - 1;
        }
    }
    Some(out)
}

// "string" of the ssh wire format: 4 bytes of length, then the bytes
fn wire_string(data: &[u8], at: usize) -> Option<(&[u8], usize)> {
    let length = u32::from_be_bytes(data.get(at..at + 4)?.try_into().ok()?) as usize;
    let end = at.checked_add(4)?.checked_add(length)?;
    Some((data.get(at + 4..end)?, end))
}

/**
 * The public key which is written inside an OpenSSH private key file.
 * The file ("-----BEGIN OPENSSH PRIVATE KEY-----") starts with a part which is never encrypted,
 * also when the key has a passphrase: "openssh-key-v1", the names of the cipher and of the kdf,
 * the number of keys, and the public key. Only that part is read here.
 * None: not such a file (e.g. the old PEM format, which has no readable public part).
 */
fn public_blob_of_private(text: &str) -> Option<Vec<u8>> {
    const BEGIN: &str = "-----BEGIN OPENSSH PRIVATE KEY-----";
    const END: &str = "-----END OPENSSH PRIVATE KEY-----";
    let body = text.split_once(BEGIN)?.1.split_once(END)?.0;
    let data = base64_decode(body)?;
    let rest = data.strip_prefix(b"openssh-key-v1\0")?;
    let (_cipher, at) = wire_string(rest, 0)?;
    let (_kdf, at) = wire_string(rest, at)?;
    let (_kdf_options, at) = wire_string(rest, at)?;
    // number of keys
    let at = at.checked_add(4).filter(|at| *at <= rest.len())?;
    let (blob, _) = wire_string(rest, at)?;
    Some(blob.to_vec())
}

/**
 * Does the private key file have a passphrase? Read from the part of the file which is never
 * encrypted: the name of its cipher ("none": no passphrase). None: can't be told (no such
 * file, an old format).
 */
pub fn private_key_has_passphrase(path: &str) -> Option<bool> {
    const BEGIN: &str = "-----BEGIN OPENSSH PRIVATE KEY-----";
    const END: &str = "-----END OPENSSH PRIVATE KEY-----";
    let text = fs::read(expand_tilde(path)).ok().map(|bytes| String::from_utf8_lossy(&bytes).to_string())?;
    let body = text.split_once(BEGIN)?.1.split_once(END)?.0;
    let data = base64_decode(body)?;
    let rest = data.strip_prefix(b"openssh-key-v1\0")?;
    let (cipher, _) = wire_string(rest, 0)?;
    Some(cipher != b"none")
}

fn supported(name: &str, value: &str, blob: &[u8]) -> Result<(), String> {
    let kind = ssenc::ssh_key_type(blob).map_err(|e| format!("{name}=>{value}<: {e}"))?;
    if kind != "ssh-ed25519" && kind != "ssh-rsa" {
        return Err(format!(
            "{name}=>{value}<: key type >{kind}< is not supported, only ssh-ed25519 and ssh-rsa (their signatures are deterministic)"
        ));
    }
    Ok(())
}

// value of GITZ_SSH_KEY (or the argument of "gitz rekey") -> key
pub fn key_from(name: &str, value: &str) -> Result<KeyRef, String> {
    if value.starts_with("SHA256:") {
        return Ok(KeyRef {
            key: Key::ssh_fingerprint(value),
            fingerprint: value.to_string(),
            file: None,
            private: None,
            name: name.to_string(),
        });
    }
    let path = expand_tilde(value);
    let shown = path.display().to_string();
    let text = fs::read(&path).map(|bytes| String::from_utf8_lossy(&bytes).to_string()).map_err(|e| {
        format!(
            "{name}=>{value}< is not a key file which can be read: {e}\n  it has to be the path of a private key file, of a public key file (*.pub), or a fingerprint (SHA256:...)"
        )
    })?;

    // a private key file: only its public part is needed, the key itself has to be in the ssh-agent
    if text.contains("PRIVATE KEY-----") {
        let public = format!("{shown}.pub");
        let blob = match fs::read_to_string(&public).ok().and_then(|text| ssenc::ssh_parse_public_key(&text).ok()) {
            Some(blob) => blob,
            None => public_blob_of_private(&text).ok_or_else(|| {
                format!(
                    "{name}=>{value}<: the public key can't be read from this private key file (an old format?) and there is no >{public}<\n  create it: ssh-keygen -y -f \"{shown}\" > \"{public}\""
                )
            })?,
        };
        supported(name, value, &blob)?;
        let fingerprint = ssenc::ssh_fingerprint(&blob);
        return Ok(KeyRef {
            // the agent is asked for the key with this fingerprint
            key: Key::ssh_fingerprint(fingerprint.clone()),
            fingerprint,
            file: Some(shown.clone()),
            private: Some(shown),
            name: name.to_string(),
        });
    }

    let blob = ssenc::ssh_parse_public_key(&text)
        .map_err(|e| format!("{name}=>{value}<: {e} (it has to be a key file made by ssh-keygen: the private one or the public one, *.pub)"))?;
    supported(name, value, &blob)?;
    Ok(KeyRef {
        key: Key::ssh_public_key(text),
        fingerprint: ssenc::ssh_fingerprint(&blob),
        private: shown.strip_suffix(".pub").map(str::to_string),
        file: Some(shown),
        name: name.to_string(),
    })
}

pub fn undefined() -> String {
    format!(
        "env var {ENV_KEY} is not defined: it has to name the key of the ssh-agent to encrypt with, e.g.\n  export {ENV_KEY}=\"${{HOME}}/.ssh/gitz\"      (the path of a private or public key file, or a fingerprint SHA256:...)"
    )
}

pub fn env_key() -> Result<KeyRef, String> {
    let value = env(ENV_KEY).ok_or_else(undefined)?;
    key_from(ENV_KEY, &value)
}

fn explain(key: &KeyRef, e: ssenc::Error) -> String {
    match e.kind {
        ErrorKind::Env => format!(
            "{}\n  the key of {} ({}) has to be loaded in the ssh-agent:\n    {}\n  check: ssh-add -l",
            e.message,
            key.name,
            key.fingerprint,
            key.ssh_add()
        ),
        _ => format!("{}: {}", e.kind.as_str(), e.message),
    }
}

// Is the key usable right now? A real signature is asked for: the only proof.
pub fn check_agent(key: &KeyRef) -> Result<(), String> {
    ssenc::encrypt(b"", std::slice::from_ref(&key.key), &EncryptOptions::default())
        .map(|_| ())
        .map_err(|e| explain(key, e))
}

fn inspect(data: &[u8]) -> Option<InspectResult> {
    if !data.starts_with(MAGIC) {
        return None;
    }
    ssenc::inspect(data).ok()
}

pub fn is_encrypted(data: &[u8]) -> bool {
    inspect(data).is_some()
}

// what opens an encrypted file: fingerprints of ssh keys, "password". None: not encrypted
pub fn slots(data: &[u8]) -> Option<Vec<String>> {
    let slots = match inspect(data)? {
        InspectResult::Lines { slots, .. } => slots,
        InspectResult::Blob { slots, .. } => slots,
    };
    Some(
        slots
            .into_iter()
            .map(|s| match s {
                SlotInfo::Ssh { fingerprint, .. } => fingerprint,
                SlotInfo::Pw { .. } => "password".to_string(),
            })
            .collect(),
    )
}

fn other_key(key: &KeyRef, encrypted: &[u8]) -> String {
    format!(
        "it is encrypted for [{}], {} is {}",
        slots(encrypted).unwrap_or_default().join(", "),
        key.name,
        key.fingerprint
    )
}

/**
 * previous: the version which is stored now. Its data key and key lines are reused, so the
 * lines which did not change stay byte for byte the same, and a file without a change gives
 * exactly the stored file (git sees: not modified).
 * Text is encrypted line by line, anything else as a blob: decided by the library (Auto),
 * with previous its mode is kept.
 */
pub fn encrypt(plain: &[u8], key: &KeyRef, previous: Option<&[u8]>) -> Result<Vec<u8>, String> {
    let opts = EncryptOptions {
        mode: Some(Mode::Auto),
        previous: previous.map(|p| p.to_vec()),
        ..Default::default()
    };
    ssenc::encrypt(plain, std::slice::from_ref(&key.key), &opts)
        .map(String::into_bytes)
        .map_err(|e| match (previous, e.kind) {
            (Some(previous), ErrorKind::Auth) => format!(
                "the stored version can't be opened with this key: {}\n  (after \"gitz rekey\": {} has to name the new key)",
                other_key(key, previous),
                key.name
            ),
            _ => explain(key, e),
        })
}

pub fn decrypt(encrypted: &[u8], key: &KeyRef) -> Result<Vec<u8>, String> {
    ssenc::decrypt(encrypted, &key.key).map_err(|e| match e.kind {
        ErrorKind::Auth => format!("can't be opened with this key: {}", other_key(key, encrypted)),
        _ => explain(key, e),
    })
}

// rewrap: only the key lines at the top change, the rest stays byte for byte
pub fn rekey(encrypted: &[u8], old: &KeyRef, new: &KeyRef, rewrap: bool) -> Result<Vec<u8>, String> {
    let opts = RekeyOptions {
        rotate_data_key: !rewrap,
        kdf: None,
    };
    ssenc::rekey(encrypted, &old.key, std::slice::from_ref(&new.key), &opts)
        .map(String::into_bytes)
        .map_err(|e| match e.kind {
            ErrorKind::Auth => format!("can't be opened with the old key: {}", other_key(old, encrypted)),
            // the agent is asked twice: with the old key (to open) and with the new one (to make its key line)
            ErrorKind::Env => format!(
                "{}\n  both keys have to be loaded in the ssh-agent: {} ({}) and {} ({})\n  check: ssh-add -l",
                e.message, old.name, old.fingerprint, new.name, new.fingerprint
            ),
            _ => format!("{}: {}", e.kind.as_str(), e.message),
        })
}

// ------------------------------------------------------------------------- GITZ_ENV

// what the agent signs for the password of GITZ_ENV. Another namespace than the one of the
// files of GITZ_LIST ("ssenc-v1@stopsopa"): a signature made for one is useless for the other
const ENV_NAMESPACE: &[u8] = b"gitz-env-v1@stopsopa";
const ENV_MESSAGE: &[u8] = b"gitz env password";

/**
 * The password of GITZ_ENV (the values of the files of that list): made from the key of the ssh-agent the
 * same way the encryption of the files of GITZ_LIST gets its key, a signature of the agent put
 * through HKDF. Nothing is stored and nothing is asked: whoever has the key in the agent has
 * the password, in every clone the same one.
 *
 *   signature = what the agent signs with the key, in the layout of "ssh-keygen -Y sign":
 *               "SSHSIG" + string("gitz-env-v1@stopsopa") + string("") + string("sha512")
 *               + string(SHA-512("gitz env password"))
 *   password  = base64url(HKDF-SHA-256(signature, info = "gitz/env-password/v1"))   43 characters
 *
 * ssh-ed25519 and ssh-rsa sign the same data always the same way: the password never changes
 * for a key. Another key (gitz rekey): another password.
 */
pub fn env_password(key: &KeyRef) -> Result<String, String> {
    use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
    use sha2::{Digest, Sha512};

    let mut data = b"SSHSIG".to_vec();
    data.extend_from_slice(&crate::agent::wire(ENV_NAMESPACE));
    data.extend_from_slice(&crate::agent::wire(b""));
    data.extend_from_slice(&crate::agent::wire(b"sha512"));
    data.extend_from_slice(&crate::agent::wire(&Sha512::digest(ENV_MESSAGE)));

    let (kind, signature) = crate::agent::sign(&key.fingerprint, &data).map_err(|e| {
        format!(
            "{e}\n  the key of {} ({}) has to be loaded in the ssh-agent:\n    {}\n  check: ssh-add -l",
            key.name,
            key.fingerprint,
            key.ssh_add()
        )
    })?;
    // only these two give the same signature every time
    let expected: &[u8] = match kind.as_str() {
        "ssh-ed25519" => b"ssh-ed25519",
        "ssh-rsa" => b"rsa-sha2-512",
        other => {
            return Err(format!(
                "{}: key type >{other}< is not supported, only ssh-ed25519 and ssh-rsa (their signatures are deterministic)",
                key.name
            ))
        }
    };
    let whole = crate::agent::read_wire(&signature, 0)
        .and_then(|(algorithm, next)| crate::agent::read_wire(&signature, next).map(|(_, end)| (algorithm, end)))
        .is_some_and(|(algorithm, end)| end == signature.len() && algorithm == expected);
    if !whole {
        return Err("the ssh-agent returned an unexpected signature".to_string());
    }
    Ok(URL_SAFE_NO_PAD.encode(ssenc::prim::hkdf32(&signature, None, b"gitz/env-password/v1")))
}

#[cfg(test)]
mod tests {
    use super::*;

    // a key generated only for this test (ssh-keygen -t ed25519 -N ""), used nowhere
    const PRIVATE: &str = "-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACAcKL5/9wjBflhcDNHI3/RO36fhlJa8JyrO8o+0tg7PwwAAAJgg6WzZIOls
2QAAAAtzc2gtZWQyNTUxOQAAACAcKL5/9wjBflhcDNHI3/RO36fhlJa8JyrO8o+0tg7Pww
AAAEC3FkGG8BPaIXLX4jOL8OMUfnHGA7YxkN1rP5lQw1Z3hRwovn/3CMF+WFwM0cjf9E7f
p+GUlrwnKs7yj7S2Ds/DAAAADmdpdHotdW5pdC10ZXN0AQIDBAUGBw==
-----END OPENSSH PRIVATE KEY-----
";
    const PUBLIC: &str = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBwovn/3CMF+WFwM0cjf9E7fp+GUlrwnKs7yj7S2Ds/D gitz-unit-test";

    #[test]
    fn public_part_of_a_private_key() {
        let from_private = public_blob_of_private(PRIVATE).expect("the public part");
        let from_public = ssenc::ssh_parse_public_key(PUBLIC).expect("the public key file");
        assert_eq!(from_private, from_public);
        assert_eq!(ssenc::ssh_key_type(&from_private).unwrap(), "ssh-ed25519");
    }

    #[test]
    fn not_a_private_key() {
        assert!(public_blob_of_private("").is_none());
        assert!(public_blob_of_private(PUBLIC).is_none());
        assert!(public_blob_of_private("-----BEGIN RSA PRIVATE KEY-----\nMIIE\n-----END RSA PRIVATE KEY-----\n").is_none());
        assert!(public_blob_of_private("-----BEGIN OPENSSH PRIVATE KEY-----\nb3Blbg==\n-----END OPENSSH PRIVATE KEY-----\n").is_none());
    }

    #[test]
    fn base64() {
        assert_eq!(base64_decode("aGVsbG8=").unwrap(), b"hello");
        assert_eq!(base64_decode("aGVs\nbG8h").unwrap(), b"hello!");
        assert!(base64_decode("a*b").is_none());
    }
}
