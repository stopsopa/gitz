/**
 * GITZ_ENV: an env file whose VALUES are encrypted, one by one, while the names of the
 * variables, the comments and the layout of the file stay readable. It is what
 * https://github.com/stopsopa/securenv does, compiled into gitz, in the very same format
 * (its version 3), byte for byte:
 *
 *   git add (clean filter)       is   securenv encrypt .env <stored> --mask ENCODEMASK --password "..."
 *   checkout (smudge filter)     is   securenv decrypt <stored> .env --mask ENCODEMASK --password "..."
 *
 * with the password made by gitz from the key of the ssh-agent (crypto::env_password).
 *
 *   # working directory                  # stored in git
 *   ENCODEMASK="/^SECRET_/"              ENCODEMASK="/^SECRET_/"
 *   DB_HOST="localhost"                  DB_HOST="localhost"
 *   SECRET_KEY='abc' # inline            SECRET_KEY="securenv:A2Q6RCZ..."
 *   ## a comment with two #              ## securenv:A17QNcu5..."
 *
 * What is encrypted:
 *   - the value of every variable whose NAME matches the mask. The mask is a regular
 *     expression, the value of a variable of that same file (default name: ENCODEMASK, another
 *     one: GITZ_MASK in gitz.sh), else of the environment. "<dollar>" in it means "$", and it
 *     can be written between slashes: /^SECRET_/
 *   - everything after "=" as it is (quotes, an inline comment, all lines of a quoted value
 *     which spans lines), and it comes back exactly so
 *   - every comment line which starts with ## (the text after it), whatever the mask says
 *
 * The encryption is deterministic: the same password + name + value always give the same
 * text. That is what makes it work as a filter of git: a file which did not change gives the
 * same stored file (git sees: not modified), and one edited value changes one stored line.
 *
 * One difference to securenv: a value which already starts with "securenv:" is not encrypted
 * again. The filter gets such a file in a clone where "gitz init" was not run yet (the working
 * file is the stored one), and it has to pass unchanged.
 * Each value is tied to the name of its variable: moved under another name it doesn't open.
 *
 *   key   = Argon2id(password, salt = first 16 bytes of SHA-256("securenv:v3:salt:" + name))
 *   value = "securenv:" + base64(0x03 + AES-256-GCM-SIV(key, nonce of zeros, ad = name))
 */
use std::collections::HashMap;

use aes_gcm_siv::aead::{Aead, KeyInit, Payload};
use aes_gcm_siv::{Aes256GcmSiv, Nonce};
use base64::{engine::general_purpose::STANDARD as BASE64, Engine};
use regex::Regex;
use sha2::{Digest, Sha256};

// what an encrypted value starts with
pub const PREFIX: &str = "securenv:";
// the variable of the env file which holds the mask, when gitz.sh has no GITZ_MASK
pub const DEFAULT_MASK: &str = "ENCODEMASK";

// version 3 of securenv: the only one gitz writes and reads
const VERSION: u8 = 0x03;
const SALT_DOMAIN: &[u8] = b"securenv:v3:salt:";
const SALT_LEN: usize = 16;
const TAG_LEN: usize = 16;
// Fixed nonce. Safe only with AES-GCM-SIV (nonce-misuse resistant, RFC 8452)
const NONCE: [u8; 12] = [0u8; 12];
// what a ## comment is tied to instead of a variable name (no variable can have this name)
const COMMENT_AD: &[u8] = b"##";
// Argon2id as securenv uses it (the defaults of the argon2 crate): memory in KiB, passes, lanes
const ARGON2: (u32, u32, u32) = (19456, 2, 1);

#[derive(Clone, Copy, PartialEq)]
pub enum Mode {
    Encrypt,
    Decrypt,
}

// The key of one variable: every name has its own (the salt is made of the name).
fn cipher(password: &str, ad: &[u8]) -> Result<Aes256GcmSiv, String> {
    let mut hasher = Sha256::new();
    hasher.update(SALT_DOMAIN);
    hasher.update(ad);
    let digest = hasher.finalize();
    let key = ssenc::prim::argon2id(password.as_bytes(), &digest[..SALT_LEN], ARGON2.0, ARGON2.1, ARGON2.2)
        .map_err(|e| format!("Argon2id key derivation error: {}", e.message))?;
    Aes256GcmSiv::new_from_slice(&key).map_err(|_| "invalid AES-GCM-SIV key length".to_string())
}

// text -> base64(0x03 + ciphertext + tag). No randomness.
fn encrypt_value(plain: &str, password: &str, ad: &[u8]) -> Result<String, String> {
    let encrypted = cipher(password, ad)?
        .encrypt(Nonce::from_slice(&NONCE), Payload { msg: plain.as_bytes(), aad: ad })
        .map_err(|_| "AES-GCM-SIV encryption failed".to_string())?;
    let mut all = vec![VERSION];
    all.extend_from_slice(&encrypted);
    Ok(BASE64.encode(all))
}

fn decrypt_value(encoded: &str, password: &str, ad: &[u8]) -> Result<String, String> {
    let all = BASE64.decode(encoded).map_err(|_| "invalid base64 payload".to_string())?;
    if all.first() != Some(&VERSION) || all.len() < 1 + TAG_LEN {
        return Err("not a value of format version 3 (made by an old securenv? decrypt it with securenv and encrypt again)".to_string());
    }
    let plain = cipher(password, ad)?
        .decrypt(Nonce::from_slice(&NONCE), Payload { msg: &all[1..], aad: ad })
        .map_err(|_| "decryption failed (another key, or the value was changed or moved under another name)".to_string())?;
    String::from_utf8(plain).map_err(|_| "decrypted value is not valid UTF-8".to_string())
}

// Split trailing `\r` off a line so CRLF files keep their line endings.
fn split_cr(line: &str) -> (&str, &'static str) {
    match line.strip_suffix('\r') {
        Some(body) => (body, "\r"),
        None => (line, ""),
    }
}

// Strips surrounding quote pair (double or single) from the value.
fn unquote(value: &str) -> &str {
    let bytes = value.as_bytes();
    if bytes.len() >= 2 {
        let (first, last) = (bytes[0], bytes[bytes.len() - 1]);
        if (first == b'"' && last == b'"') || (first == b'\'' && last == b'\'') {
            return &value[1..value.len() - 1];
        }
    }
    value
}

/**
 * One line of an env file -> (lhs, key, rhs), None for comments and blank lines:
 *   lhs: everything up to and including "=" (indentation and "export " kept), copied as it is
 *   key: the name of the variable without "export ", matched against the mask
 *   rhs: everything after "=", as it is (quotes, inline comment, white space)
 *
 *   KEY="val"            -> (KEY=, KEY, "val")
 *   export KEY=val # x   -> (export KEY=, KEY, val # x)
 *     KEY = 'val'        -> (  KEY =, KEY,  'val')
 */
fn split_assignment(line: &str) -> Option<(&str, &str, &str)> {
    let trimmed = line.trim_start();
    if trimmed.is_empty() || trimmed.starts_with('#') {
        return None;
    }
    let eq = line.find('=')?;
    let name = line[..eq].trim();
    let key = match name.strip_prefix("export") {
        Some(rest) if rest.starts_with([' ', '\t']) => rest.trim_start(),
        _ => name,
    };
    if key.is_empty() {
        return None;
    }
    Some((&line[..=eq], key, &line[eq + 1..]))
}

// the quote character the value starts with (after optional white space)
fn open_quote(rhs: &str) -> Option<char> {
    rhs.trim_start().chars().next().filter(|c| *c == '"' || *c == '\'')
}

// Is the closing quote in `text`? \ escapes the next character inside double quotes only.
fn quote_closed(text: &str, quote: char) -> bool {
    let mut escaped = false;
    for c in text.chars() {
        if escaped {
            escaped = false;
        } else if c == '\\' && quote == '"' {
            escaped = true;
        } else if c == quote {
            return true;
        }
    }
    false
}

/**
 * A comment line which is encrypted: (prefix, payload). After optional spaces / tabs it starts
 * with ##, and there is something else than white space after it. prefix: everything up to the
 * payload ("  ## "), kept readable. A line with only ## and white space: None, left as it is.
 */
fn double_hash_comment(line: &str) -> Option<(&str, &str)> {
    let start = line.len() - line.trim_start_matches([' ', '\t']).len();
    let after = line[start..].strip_prefix("##")?;
    let payload = after.trim_start_matches([' ', '\t']);
    if payload.is_empty() {
        return None;
    }
    Some(line.split_at(line.len() - payload.len()))
}

// one logical element of an env file
enum Item<'a> {
    // a comment with one #, a blank line, anything not recognised: copied unchanged
    Other(&'a str),
    // a ## comment
    Comment { prefix: &'a str, payload: &'a str, cr: &'static str },
    // key=value; several lines when a quoted value is not closed in its first line
    Assign {
        lhs: &'a str,
        key: &'a str,
        // right-hand side as it is (without the \r of the last line)
        rhs: String,
        // the original text of all lines of this assignment
        raw: String,
        cr: &'static str,
    },
}

/**
 * The whole file -> items. A quoted value which is not closed in its line goes on in the next
 * ones, up to the closing quote (PEM keys, JSON). A quote which is never closed is an error:
 * better to fail than to leave a part of a secret plain.
 */
fn parse_items(content: &str) -> Result<Vec<Item<'_>>, String> {
    let lines: Vec<&str> = content.split('\n').collect();
    let mut items = Vec::new();
    let mut i = 0;
    while i < lines.len() {
        let line = lines[i];
        let line_no = i + 1;
        i += 1;

        let (body, cr) = split_cr(line);
        if let Some((prefix, payload)) = double_hash_comment(body) {
            items.push(Item::Comment { prefix, payload, cr });
            continue;
        }
        let Some((lhs, key, first_rhs)) = split_assignment(body) else {
            items.push(Item::Other(line));
            continue;
        };

        let mut raw = line.to_string();
        if let Some(quote) = open_quote(first_rhs) {
            let mut closed = quote_closed(&first_rhs.trim_start()[1..], quote);
            while !closed {
                if i >= lines.len() {
                    return Err(format!("unterminated {quote} quoted value for var '{key}' starting at line {line_no}"));
                }
                raw.push('\n');
                raw.push_str(lines[i]);
                closed = quote_closed(lines[i], quote);
                i += 1;
            }
        }
        let (raw_body, cr) = split_cr(&raw);
        let rhs = raw_body[lhs.len()..].to_string();
        items.push(Item::Assign { lhs, key, rhs, raw, cr });
    }
    Ok(items)
}

/**
 * The mask: the value of the variable `mask_var`, looked for in the file first, then in the
 * environment. "<dollar>" -> "$" (a real $ in an env file or in a shell would be expanded),
 * and the slashes around it are dropped: /^PATTERN<dollar>/ -> ^PATTERN$
 */
fn resolve_mask(mask_var: &str, storage: &HashMap<String, String>) -> Result<Regex, String> {
    let raw = storage.get(mask_var).cloned().or_else(|| std::env::var(mask_var).ok()).ok_or_else(|| {
        format!(
            "mask var '{mask_var}' not found in the file or in the environment: it has to hold the regular expression which says which variables are encrypted, e.g. a line in the file\n    {mask_var}=\"/^SECRET_/\""
        )
    })?;
    let replaced = raw.replace("<dollar>", "$");
    let trimmed = replaced.trim();
    let pattern = if trimmed.len() >= 2 && trimmed.starts_with('/') && trimmed.ends_with('/') {
        &trimmed[1..trimmed.len() - 1]
    } else {
        trimmed
    };
    Regex::new(pattern).map_err(|e| format!("invalid regex in mask var '{mask_var}' (value: '{raw}'): {e}"))
}

/**
 * The content of an env file, encrypted or decrypted: the values of the variables matched by
 * the mask, and the ## comments. Everything else, and the layout, is kept as it is.
 *
 * Encrypt: the whole right-hand side becomes "securenv:<base64>" in double quotes. A value
 * which is encrypted already is copied unchanged.
 * Decrypt: it comes back exactly as it was. A value which doesn't start with securenv: is
 * copied unchanged (so decrypting a plain file changes nothing).
 */
pub fn process(mode: Mode, content: &str, mask_var: &str, password: &str) -> Result<String, String> {
    let items = parse_items(content)?;

    // name -> value without its quotes: where the mask is looked for
    let storage: HashMap<String, String> = items
        .iter()
        .filter_map(|item| match item {
            Item::Assign { key, rhs, .. } => Some((key.to_string(), unquote(rhs.trim()).to_string())),
            _ => None,
        })
        .collect();
    let mask = resolve_mask(mask_var, &storage)?;
    apply(mode, items, mask_var, &storage, &|key| mask.is_match(key), password)
}

/**
 * Every encrypted value of the content decrypted, whatever the mask says and without needing
 * one: for "git diff" (gitz textconv), which gets the stored content of a file and nothing
 * else, not even its path. Decrypting needs no choice: an encrypted value says so itself.
 */
pub fn decrypt_all(content: &str, password: &str) -> Result<String, String> {
    apply(Mode::Decrypt, parse_items(content)?, "", &HashMap::new(), &|_| true, password)
}

// The work of process and decrypt_all. matched: is the variable of this name to be transformed
fn apply(
    mode: Mode,
    items: Vec<Item<'_>>,
    mask_var: &str,
    storage: &HashMap<String, String>,
    matched: &dyn Fn(&str) -> bool,
    password: &str,
) -> Result<String, String> {
    // The mask variable has to stay readable: encrypted, a checkout would read
    // "securenv:..." as the mask, match nothing, and leave every value encrypted without a word
    if mode == Mode::Encrypt && storage.contains_key(mask_var) && matched(mask_var) {
        return Err(format!(
            "the mask of var '{mask_var}' matches '{mask_var}' itself: it would be encrypted, and nothing could be decrypted without it. Change the mask so it doesn't match its own name"
        ));
    }

    let mut out: Vec<String> = Vec::new();
    for item in items {
        out.push(match item {
            Item::Other(line) => line.to_string(),

            // ## comments: always, whatever the mask says
            Item::Comment { prefix, payload, cr } => match mode {
                Mode::Encrypt if payload.starts_with(PREFIX) => format!("{prefix}{payload}{cr}"),
                Mode::Encrypt => {
                    let encoded = encrypt_value(payload, password, COMMENT_AD)
                        .map_err(|e| format!("encrypt failed for ## comment: {e}"))?;
                    format!("{prefix}{PREFIX}{encoded}{cr}")
                }
                Mode::Decrypt => match payload.strip_prefix(PREFIX) {
                    Some(encoded) => {
                        let plain = decrypt_value(encoded, password, COMMENT_AD)
                            .map_err(|e| format!("decrypt failed for ## comment (payload: '{payload}'): {e}"))?;
                        format!("{prefix}{plain}{cr}")
                    }
                    None => format!("{prefix}{payload}{cr}"),
                },
            },

            Item::Assign { lhs, key, rhs, raw, cr } => {
                if matched(key) {
                    match mode {
                        Mode::Encrypt if unquote(rhs.trim()).starts_with(PREFIX) => raw,
                        // the value is deliberately not in the message: it is a plain secret
                        Mode::Encrypt => {
                            let encoded = encrypt_value(&rhs, password, key.as_bytes())
                                .map_err(|e| format!("encrypt failed for var '{key}': {e}"))?;
                            format!("{lhs}\"{PREFIX}{encoded}\"{cr}")
                        }
                        Mode::Decrypt => match unquote(rhs.trim()).strip_prefix(PREFIX) {
                            Some(encoded) => {
                                let plain = decrypt_value(encoded, password, key.as_bytes())
                                    .map_err(|e| format!("decrypt failed for var '{key}': {e}"))?;
                                format!("{lhs}{plain}{cr}")
                            }
                            None => raw,
                        },
                    }
                } else {
                    raw
                }
            }
        });
    }
    // split('\n') + join("\n") keeps the new line at the end (or its lack) of the original
    Ok(out.join("\n"))
}

// does the text have any encrypted value
pub fn has_encrypted(content: &str) -> bool {
    content.contains(PREFIX)
}

/**
 * What of the content should be encrypted and is not: the names of the variables matched by
 * the mask whose value is plain, and "## comment" when a ## comment is. Empty: the content is
 * as it has to be stored. No key is needed, only the mask: this is how a stored version is
 * checked (gitz verify, the hooks, gitz status), and how the filter knows that there is
 * nothing to do.
 */
pub fn plain_names(content: &str, mask_var: &str) -> Result<Vec<String>, String> {
    let items = parse_items(content)?;
    let storage: HashMap<String, String> = items
        .iter()
        .filter_map(|item| match item {
            Item::Assign { key, rhs, .. } => Some((key.to_string(), unquote(rhs.trim()).to_string())),
            _ => None,
        })
        .collect();
    let mask = resolve_mask(mask_var, &storage)?;
    let mut names: Vec<String> = Vec::new();
    for item in &items {
        let name = match item {
            Item::Comment { payload, .. } if !payload.starts_with(PREFIX) => "## comment".to_string(),
            Item::Assign { key, rhs, .. } if mask.is_match(key) && !unquote(rhs.trim()).starts_with(PREFIX) => key.to_string(),
            _ => continue,
        };
        if !names.contains(&name) {
            names.push(name);
        }
    }
    Ok(names)
}

#[cfg(test)]
mod tests {
    use super::*;

    // made with the real securenv (v1.2.0, format version 3):
    //   securenv encrypt plain.env enc.env --mask ENCODEMASK --password "fixture-password"
    const PASSWORD: &str = "fixture-password";
    const PLAIN: &str = "# Database configuration\nENCODEMASK=\"/^(SECRET_|PEM<dollar>)/\"\nDB_HOST=\"localhost\"\nSECRET_KEY='single $quoted' # inline\nexport SECRET_API_TOKEN=\"tok en\"\n  SECRET_SPACED = value\n## hidden comment\n##   \nPEM=\"-----BEGIN\nline two\n-----END\"\nAPP_ENV=development\n";
    const ENCRYPTED: &str = "# Database configuration\nENCODEMASK=\"/^(SECRET_|PEM<dollar>)/\"\nDB_HOST=\"localhost\"\nSECRET_KEY=\"securenv:AzjD7eyL1nao5/ZKJBWs8Qam2/vzLoyScEnWFqUHfAYIM54veMfvXcjF\"\nexport SECRET_API_TOKEN=\"securenv:A2Q6RCZ/qqrr9Q1LH4XcbhD8LVxzIIrifQ==\"\n  SECRET_SPACED =\"securenv:Az3kACisIbDQIAsGgP/qFzpP2fCjwH8=\"\n## securenv:A17QNcu5iHr91M12Cl2Ng7TsaE1yVIMlhGRut+RrRQ==\n##   \nPEM=\"securenv:AxUl99KXLEnnM5Y6pKbDo7APqAA6n/f9nGGbmiPTjbM4e2JcdPeazFcprZI43Gw=\"\nAPP_ENV=development\n";

    #[test]
    fn the_same_bytes_as_securenv() {
        assert_eq!(process(Mode::Encrypt, PLAIN, "ENCODEMASK", PASSWORD).unwrap(), ENCRYPTED);
        assert_eq!(process(Mode::Decrypt, ENCRYPTED, "ENCODEMASK", PASSWORD).unwrap(), PLAIN);
    }

    #[test]
    fn layout_is_kept() {
        for text in ["M=x", "M=^S\r\nS1=a\r\n## c\r\n", "M=^S\n\n\n  # one hash\nS=\n", "M=^S\nS='a\nb'\nexport\tS2 = \"x\\\"y\" # c"] {
            let encrypted = process(Mode::Encrypt, text, "M", "p").unwrap();
            assert_eq!(process(Mode::Decrypt, &encrypted, "M", "p").unwrap(), text, ">{text}<");
            assert!(encrypted.lines().count() <= text.lines().count());
        }
        // \r\n stays at the end of an encrypted line
        let encrypted = process(Mode::Encrypt, "M=^S\r\nS1=a\r\n", "M", "p").unwrap();
        assert!(encrypted.starts_with("M=^S\r\nS1=\"securenv:") && encrypted.ends_with("\"\r\n"), "{encrypted}");
    }

    #[test]
    fn only_what_the_mask_matches() {
        let encrypted = process(Mode::Encrypt, "M=/^A<dollar>/\nA=1\nAB=2\n# c\n", "M", "p").unwrap();
        assert!(encrypted.contains("A=\"securenv:") && encrypted.contains("\nAB=2\n# c\n"), "{encrypted}");
        // the mask of the environment, when the file has none
        std::env::set_var("GITZ_UNIT_TEST_MASK", "^B");
        let encrypted = process(Mode::Encrypt, "A=1\nB=2\n", "GITZ_UNIT_TEST_MASK", "p").unwrap();
        assert!(encrypted.starts_with("A=1\nB=\"securenv:"), "{encrypted}");
    }

    #[test]
    fn deterministic_and_tied_to_password_and_name() {
        let one = process(Mode::Encrypt, "M=^[AB]\nA=1\nB=1\n", "M", "p").unwrap();
        assert_eq!(one, process(Mode::Encrypt, "M=^[AB]\nA=1\nB=1\n", "M", "p").unwrap());
        let lines: Vec<&str> = one.lines().collect();
        // the same value under two names: two different texts
        assert_ne!(lines[1].split_once('=').unwrap().1, lines[2].split_once('=').unwrap().1);
        assert_ne!(one, process(Mode::Encrypt, "M=^[AB]\nA=1\nB=1\n", "M", "other").unwrap());

        let e = process(Mode::Decrypt, &one, "M", "other").unwrap_err();
        assert!(e.contains("decrypt failed for var 'A'"), "{e}");
        // the value of A moved under B
        let moved = format!("M=^[AB]\nB={}\n", lines[1].split_once('=').unwrap().1);
        let e = process(Mode::Decrypt, &moved, "M", "p").unwrap_err();
        assert!(e.contains("decrypt failed for var 'B'"), "{e}");
    }

    #[test]
    fn refuses() {
        for (text, part) in [
            ("A=1\n", "mask var 'M' not found"),
            ("M=(\nA=1\n", "invalid regex in mask var 'M'"),
            ("M=.\nA=1\n", "matches 'M' itself"),
            ("M=^A\nA=\"never closed\nB=2\n", "unterminated \" quoted value for var 'A' starting at line 2"),
        ] {
            let e = process(Mode::Encrypt, text, "M", "p").unwrap_err();
            assert!(e.contains(part), ">{text}< gave >{e}<, expected >{part}<");
        }
        for (text, part) in [
            ("M=^A\nA=\"securenv:!!!\"\n", "invalid base64"),
            ("M=^A\nA=\"securenv:AQID\"\n", "not a value of format version 3"),
            ("M=^A\n## securenv:AwAAAAAAAAAAAAAAAAAAAAAAAA==\n", "decrypt failed for ## comment"),
        ] {
            let e = process(Mode::Decrypt, text, "M", "p").unwrap_err();
            assert!(e.contains(part), ">{text}< gave >{e}<, expected >{part}<");
        }
    }

    #[test]
    fn encrypting_twice_changes_nothing() {
        assert_eq!(process(Mode::Encrypt, ENCRYPTED, "ENCODEMASK", PASSWORD).unwrap(), ENCRYPTED);
        // a half encrypted file: only what is still plain is encrypted
        let half = ENCRYPTED.replace("DB_HOST=\"localhost\"", "DB_HOST=\"localhost\"\nSECRET_NEW=1");
        let whole = process(Mode::Encrypt, &half, "ENCODEMASK", PASSWORD).unwrap();
        assert_eq!(whole.replace(whole.lines().nth(3).unwrap(), "").replace("\n\n", "\n"), ENCRYPTED);
        assert!(whole.lines().nth(3).unwrap().starts_with("SECRET_NEW=\"securenv:"));
    }

    #[test]
    fn decrypts_everything_without_a_mask() {
        assert_eq!(decrypt_all(ENCRYPTED, PASSWORD).unwrap(), PLAIN);
        assert_eq!(decrypt_all(PLAIN, PASSWORD).unwrap(), PLAIN);
        assert!(decrypt_all(ENCRYPTED, "other").unwrap_err().contains("decrypt failed for"));
    }

    #[test]
    fn what_is_still_plain() {
        assert_eq!(plain_names(PLAIN, "ENCODEMASK").unwrap(), vec!["SECRET_KEY", "SECRET_API_TOKEN", "SECRET_SPACED", "## comment", "PEM"]);
        assert_eq!(plain_names(ENCRYPTED, "ENCODEMASK").unwrap(), Vec::<String>::new());
        assert!(has_encrypted(ENCRYPTED) && !has_encrypted(PLAIN));
        assert!(plain_names("A=1\n", "ENCODEMASK").unwrap_err().contains("mask var 'ENCODEMASK' not found"));
    }

    #[test]
    fn decrypt_leaves_plain_values() {
        let text = "M=^A\nA=plain\n## plain comment\n";
        assert_eq!(process(Mode::Decrypt, text, "M", "p").unwrap(), text);
    }
}
