/**
 * GITZ_ENV: what "gitz init", "gitz status" and "gitz rekey" do about the files of that list.
 *
 *   GITZ_ENV=(
 *       ".env"
 *   )
 *   GITZ_MASK="ENCODEMASK"          optional, ENCODEMASK is the default
 *
 * A file of GITZ_ENV is an ordinary file of the repository, committed like any other. The
 * difference to GITZ_LIST: there the whole file is encrypted, here only the VALUES (those
 * whose variable name matches the mask, and ## comments), so in git the file stays readable
 * but for its secrets. In the working directory it is plain.
 *
 * It goes through the same filter of git as the files of GITZ_LIST (filter.rs): git add
 * encrypts the values, checkout / pull decrypt them. Nothing has to be run by hand, there
 * is no second file and no command for it. How a value is encrypted: envcrypt.rs. The
 * password: crypto::env_password, made from the key of GITZ_SSH_KEY in the ssh-agent.
 *
 * Whether a stored version is fine is read from its content, no key is needed: every
 * variable matched by the mask has to have a value which starts with "securenv:".
 */
use std::collections::HashMap;
use std::fs;

use crate::config::{self, CONFIG};
use crate::crypto::{self, KeyRef};
use crate::envcrypt::{self, Mode};
use crate::repo::Repo;
use crate::util::{red_out, write_atomic};

// content of a blob of git as text, None: no such blob, or not a text
fn blob(repo: &Repo, id: &str) -> Option<String> {
    repo.raw(&["cat-file", "blob", id], None)
        .ok()
        .filter(|out| out.success())
        .and_then(|out| String::from_utf8(out.stdout).ok())
}

// ------------------------------------------------------------------------- init

/**
 * A clone made before "gitz init" has the files of GITZ_ENV in the working directory as they
 * are stored: with encrypted values. They are decrypted in place.
 * Only files which still are exactly the staged version are touched, and all of them are
 * decrypted before the first one is written: a key which can't open them changes nothing.
 * Returns the paths which were decrypted.
 */
pub fn decrypt_working(repo: &Repo) -> Result<Vec<String>, String> {
    let env = config::load_env(&repo.root)?;
    if env.files.is_empty() {
        return Ok(Vec::new());
    }
    let index = repo.index()?;
    let mut encrypted: Vec<(String, String)> = Vec::new();
    for path in &env.files {
        let Some(id) = index.get(path) else { continue };
        let Ok(content) = fs::read_to_string(repo.root.join(path)) else { continue };
        if envcrypt::has_encrypted(&content) && blob(repo, id).as_deref() == Some(content.as_str()) {
            encrypted.push((path.clone(), content));
        }
    }
    if encrypted.is_empty() {
        return Ok(Vec::new());
    }
    let password = crypto::env_password(&crypto::env_key()?)?;

    let mut plain: Vec<(String, String)> = Vec::new();
    for (path, content) in &encrypted {
        let text = envcrypt::process(Mode::Decrypt, content, &env.mask, &password).map_err(|e| format!(">{path}<: {e}"))?;
        plain.push((path.clone(), text));
    }
    for (path, content) in &plain {
        let file = repo.root.join(path);
        let permissions = fs::metadata(&file).map(|m| m.permissions()).ok();
        write_atomic(&file, content.as_bytes())?;
        if let Some(permissions) = permissions {
            let _ = fs::set_permissions(&file, permissions);
        }
    }
    // git remembers the file it wrote (the one with encrypted values): staged again through the
    // filter it gets the very same stored version, and git remembers the file as it is now
    let paths: Vec<String> = plain.into_iter().map(|(path, _)| path).collect();
    crate::commands::restage(repo, &paths)?;
    Ok(paths)
}

// ------------------------------------------------------------------------- status

// one stored version of a file of GITZ_ENV in words, and whether it is fine
fn stored_state(repo: &Repo, id: &str, mask: &str) -> (String, bool) {
    let Some(content) = blob(repo, id) else {
        return (red_out("not a text file"), false);
    };
    match envcrypt::plain_names(&content, mask) {
        Ok(names) if names.is_empty() => ("values encrypted".to_string(), true),
        Ok(names) => (red_out(&format!("PLAIN: {}", names.join(", "))), false),
        Err(e) => (red_out(&e), false),
    }
}

/**
 * The part of "gitz status" about GITZ_ENV: every file on the same four levels as the files
 * of GITZ_LIST (working directory, staged, last commit, remote). Nothing is printed when the
 * list is empty. Returns false when something is wrong (a value stored plain, a file with
 * encrypted values in the working directory, a file the filter would refuse).
 */
pub fn status(repo: &Repo) -> bool {
    let env = match config::load_env(&repo.root) {
        Ok(env) if !env.files.is_empty() => env,
        _ => return true,
    };
    let mut fine = true;
    let upstream = repo.git(&["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"]).ok();
    let mut snapshots: Vec<(String, Option<HashMap<String, String>>)> = vec![
        ("staged".to_string(), repo.index().ok()),
        ("last commit".to_string(), repo.tree("HEAD").ok().flatten()),
    ];
    if let Some(upstream) = &upstream {
        snapshots.push((format!("remote ({upstream})"), repo.tree(upstream).ok().flatten()));
    }

    println!();
    println!(
        "GITZ_ENV: {} file(s), stored in git with encrypted values (mask var: {})",
        env.files.len(),
        env.mask
    );
    for path in &env.files {
        println!("{path}");
        match fs::read_to_string(repo.root.join(path)) {
            Err(_) => println!("    {:<24} -", "working directory"),
            Ok(content) => match envcrypt::plain_names(&content, &env.mask) {
                Ok(_) if envcrypt::has_encrypted(&content) => {
                    fine = false;
                    println!("    {:<24} {}", "working directory", red_out("ENCRYPTED VALUES, not decrypted here  ->  gitz init"));
                }
                Ok(_) => println!("    {:<24} plain", "working directory"),
                Err(e) => {
                    fine = false;
                    println!("    {:<24} {}", "working directory", red_out(&format!("git add will refuse it: {e}")));
                }
            },
        }
        for (name, files) in &snapshots {
            let state = files.as_ref().and_then(|files| files.get(path)).map(|id| stored_state(repo, id, &env.mask));
            match state {
                Some((text, ok)) => {
                    fine = fine && ok;
                    println!("    {name:<24} {text}");
                }
                None => println!("    {name:<24} -"),
            }
        }
    }
    fine
}

// ------------------------------------------------------------------------- rekey

/**
 * gitz rekey: the password of GITZ_ENV comes from the key, so another key is another password
 * and every stored value has to be encrypted again: opened with the old key, encrypted with
 * the new one. Like for GITZ_LIST the STAGED versions are rewritten, the working directory
 * (plain) is not touched. Nothing is written here.
 *
 * entries: path -> (mode, id) of what is staged.
 * Returns (path, mode, new content to stage) and the lines about what was skipped.
 */
pub fn rekey(
    repo: &Repo,
    old: &KeyRef,
    new: &KeyRef,
    entries: &HashMap<String, (String, String)>,
) -> Result<(Vec<(String, String, Vec<u8>)>, Vec<String>), String> {
    let env = config::load_env(&repo.root)?;
    let mut prepared = Vec::new();
    let mut skipped = Vec::new();
    let mut passwords: Option<(String, String)> = None;
    for path in &env.files {
        let Some((mode, id)) = entries.get(path) else {
            skipped.push(format!("{path} (GITZ_ENV: not in git)"));
            continue;
        };
        let content = blob(repo, id).ok_or_else(|| format!(">{path}< is not a text file"))?;
        let plain_left = envcrypt::plain_names(&content, &env.mask).map_err(|e| format!(">{path}<: {e}"))?;
        if !plain_left.is_empty() {
            return Err(format!(
                ">{path}< is staged with PLAIN values ({}), encrypt it first: git add --renormalize -- \"{path}\"",
                plain_left.join(", ")
            ));
        }
        if !envcrypt::has_encrypted(&content) {
            skipped.push(format!("{path} (GITZ_ENV: no encrypted value in it)"));
            continue;
        }
        if passwords.is_none() {
            passwords = Some((crypto::env_password(old)?, crypto::env_password(new)?));
        }
        let (old_password, new_password) = passwords.as_ref().expect("set above");
        let plain = match envcrypt::process(Mode::Decrypt, &content, &env.mask, old_password) {
            Ok(plain) => plain,
            // gitz rekey run a second time
            Err(_) if envcrypt::process(Mode::Decrypt, &content, &env.mask, new_password).is_ok() => {
                skipped.push(format!("{path} (GITZ_ENV: already for the new key)"));
                continue;
            }
            Err(e) => return Err(format!(">{path}<: can't be opened with the old key: {e}")),
        };
        let rekeyed = envcrypt::process(Mode::Encrypt, &plain, &env.mask, new_password).map_err(|e| format!(">{path}<: {e}"))?;
        prepared.push((path.clone(), mode.clone(), rekeyed.into_bytes()));
    }
    Ok((prepared, skipped))
}

// what is said when a file of GITZ_ENV can't be handled, with the name of the list in it
pub fn listed_twice(path: &str) -> String {
    format!(">{path}< is on GITZ_LIST and in GITZ_ENV of {CONFIG}: a file is encrypted either as a whole (GITZ_LIST) or by its values (GITZ_ENV)")
}
