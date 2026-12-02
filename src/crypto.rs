/**
 * The encryption: everything goes through the library of https://github.com/stopsopa/encrypt
 * (crate "ssenc", format ssenc1), compiled into this binary.
 *
 *   GITZ_SSH_KEY    which key: the path of a public key file (*.pub), or the fingerprint
 *                   (SHA256:...) of a key. The key has to be loaded in the ssh-agent
 *                   (SSH_AUTH_SOCK): the library asks the agent for a signature, the private
 *                   key never leaves it.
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
    // the path of the public key file, None when the key was given as a fingerprint
    pub file: Option<String>,
    // where it came from, for messages: "GITZ_SSH_KEY" or "<new key>"
    pub name: String,
}

impl KeyRef {
    // how to load this key into the agent
    pub fn ssh_add(&self) -> String {
        match &self.file {
            Some(file) => match file.strip_suffix(".pub") {
                Some(private) => format!("ssh-add \"{private}\""),
                None => "ssh-add <the private key of that public key>".to_string(),
            },
            None => "ssh-add <the private key with that fingerprint>".to_string(),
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

// value of GITZ_SSH_KEY (or the argument of "gitz rekey") -> key
pub fn key_from(name: &str, value: &str) -> Result<KeyRef, String> {
    if value.starts_with("SHA256:") {
        return Ok(KeyRef {
            key: Key::ssh_fingerprint(value),
            fingerprint: value.to_string(),
            file: None,
            name: name.to_string(),
        });
    }
    let path = expand_tilde(value);
    let text = fs::read_to_string(&path).map_err(|e| {
        format!("{name}=>{value}< is neither a fingerprint (SHA256:...) nor a public key file which can be read: {e}")
    })?;
    let blob = ssenc::ssh_parse_public_key(&text)
        .map_err(|e| format!("{name}=>{value}<: {e} (it has to be the PUBLIC key file, *.pub)"))?;
    let kind = ssenc::ssh_key_type(&blob).map_err(|e| format!("{name}=>{value}<: {e}"))?;
    if kind != "ssh-ed25519" && kind != "ssh-rsa" {
        return Err(format!(
            "{name}=>{value}<: key type >{kind}< is not supported, only ssh-ed25519 and ssh-rsa (their signatures are deterministic)"
        ));
    }
    Ok(KeyRef {
        key: Key::ssh_public_key(text),
        fingerprint: ssenc::ssh_fingerprint(&blob),
        file: Some(path.display().to_string()),
        name: name.to_string(),
    })
}

pub fn undefined() -> String {
    format!(
        "env var {ENV_KEY} is not defined: it has to name the key of the ssh-agent to encrypt with, e.g.\n  export {ENV_KEY}=\"${{HOME}}/.ssh/gitz.pub\"      (a public key file, or a fingerprint SHA256:...)"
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
