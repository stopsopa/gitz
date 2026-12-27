/**
 * The commands a person calls: gitz init, add, remove, status, rekey.
 * All of them work on the repository of the current directory (any directory inside it).
 */
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Component, Path, PathBuf};

use crate::config::{self, CONFIG, ENV_TEMPLATE, TEMPLATE_URL};
use crate::crypto::{self, KeyRef, ENV_KEY};
use crate::guard::Checker;
use crate::repo::{Repo, SETTINGS};
use crate::util::{env, fetch, green_out, join, red_out, run, write_atomic, yellow_out};

// ------------------------------------------------------------------------- init

// the gitz which git will start (filters, hooks) is the "gitz" of PATH
fn gitz_in_path() -> Result<(), String> {
    match run("gitz", &["--version"], None, None) {
        Ok(out) if out.success() => Ok(()),
        _ => Err(format!(
            "command >gitz< is not found in PATH: git starts gitz by that name (filters, hooks), so it has to be there.\n  this binary is >{}<: put its directory into PATH, e.g.\n    export PATH=\"{}:${{PATH}}\"",
            std::env::current_exe().map(|p| p.display().to_string()).unwrap_or_default(),
            std::env::current_exe()
                .ok()
                .and_then(|p| p.parent().map(|d| d.display().to_string()))
                .unwrap_or_default()
        )),
    }
}

// What makes gitz impossible in this repository, checked before anything is written.
fn preflight(repo: &Repo) -> Result<(), String> {
    gitz_in_path()?;

    let others = repo.other_filters()?;
    if !others.is_empty() {
        let shown: Vec<String> = others.iter().take(5).map(|(path, filter)| format!("{path} (filter={filter})")).collect();
        return Err(format!(
            "this repository uses another filter of git for {} file(s): {}\n  gitz puts every file of the repository through its own filter (\"* filter=gitz\"), which would turn that one off: gitz can't be used here",
            others.len(),
            shown.join(", ")
        ));
    }

    Ok(())
}

/**
 * What ties a clone to gitz, all of it inside .git (nothing of it is cloned or pushed):
 * definitions in .git/config, the block in .git/info/attributes, the hooks.
 * Safe to run again. Returns lines which say what was done.
 */
fn connect(repo: &Repo, list: &[String]) -> Result<Vec<String>, String> {
    preflight(repo)?;

    let mut done = Vec::new();
    if !repo.missing_settings().is_empty() {
        repo.write_settings()?;
        done.push("filter, diff and merge of gitz defined in .git/config".to_string());
    }
    if repo.write_attributes(list)? {
        done.push(".git/info/attributes updated (\"* filter=gitz\" and the listed files)".to_string());
    }
    if !repo.missing_hooks().is_empty() {
        let chained = repo.write_hooks()?;
        done.push("hooks installed: pre-commit, pre-push, post-checkout, post-merge".to_string());
        for name in chained {
            done.push(format!("the hook {name} which was there is kept as {name}.pre-gitz and is called first"));
        }
    }
    Ok(done)
}

fn template() -> Result<String, String> {
    let source = env(ENV_TEMPLATE).unwrap_or_else(|| TEMPLATE_URL.to_string());
    let content = fetch(&source).map_err(|e| {
        format!("can't get the template of {CONFIG} from >{source}<: {e}\n  ({ENV_TEMPLATE} can name another url or a local file)")
    })?;
    let text = String::from_utf8(content).map_err(|_| format!("the template >{source}< is not a text"))?;
    config::parse(&text).map_err(|e| format!("the template >{source}< is not a valid {CONFIG}: {e}"))?;
    Ok(text)
}

// Ok(true): gitz.sh was created
fn create_config(repo: &Repo) -> Result<bool, String> {
    let file = repo.root.join(CONFIG);
    if file.exists() {
        return Ok(false);
    }
    fs::write(&file, template()?).map_err(|e| format!("can't write >{}<: {e}", file.display()))?;
    Ok(true)
}

/**
 * A clone made before "gitz init" has the listed files in the working directory as they are
 * stored: encrypted. They are decrypted in place.
 * Only files which still are exactly the staged version are touched, and all of them are
 * decrypted before the first one is written: a key which can't open them changes nothing.
 */
fn decrypt_working_files(repo: &Repo, list: &[String]) -> Result<Vec<String>, String> {
    let index = repo.index()?;
    let mut checker = Checker::new(repo)?;
    let mut encrypted: Vec<(String, Vec<u8>)> = Vec::new();
    for path in list {
        let Some(id) = index.get(path) else { continue };
        let Ok(content) = fs::read(repo.root.join(path)) else { continue };
        if crypto::is_encrypted(&content) && checker.blob(id)?.as_deref() == Some(&content[..]) {
            encrypted.push((path.clone(), content));
        }
    }
    drop(checker);
    if encrypted.is_empty() {
        return Ok(Vec::new());
    }
    let key = crypto::env_key()?;
    crypto::check_agent(&key)?;

    let mut plain: Vec<(String, Vec<u8>)> = Vec::new();
    for (path, content) in &encrypted {
        plain.push((path.clone(), crypto::decrypt(content, &key).map_err(|e| format!(">{path}<: {e}"))?));
    }
    for (path, content) in &plain {
        let file = repo.root.join(path);
        let permissions = fs::metadata(&file).map(|m| m.permissions()).ok();
        write_atomic(&file, content)?;
        if let Some(permissions) = permissions {
            let _ = fs::set_permissions(&file, permissions);
        }
    }
    // git remembers the size of the file it wrote (the encrypted one) and calls a file with
    // another size "modified" without asking the filter. git add goes through the filter, gets
    // the very same stored version, and remembers the file as it is now.
    let paths: Vec<String> = plain.into_iter().map(|(path, _)| path).collect();
    restage(repo, &paths)?;
    Ok(paths)
}

pub fn init(args: &[String]) -> Result<i32, String> {
    if !args.is_empty() {
        return Err("usage: gitz init   (no arguments, in a git repository)".to_string());
    }
    let repo = Repo::find()?;
    // a broken gitz.sh is said before anything is changed
    let existing = config::load(&repo.root)?;

    preflight(&repo)?;
    let created = existing.is_none() && create_config(&repo)?;
    let list = existing.unwrap_or_default();

    let done = connect(&repo, &list)?;
    if created {
        println!("created {CONFIG} (the list of encrypted files, commit it)");
    }
    for line in &done {
        println!("{line}");
    }
    if !created && done.is_empty() {
        println!("everything is already in place");
    }

    if !list.is_empty() {
        match decrypt_working_files(&repo, &list) {
            Ok(paths) if !paths.is_empty() => println!("{}", green_out(&format!("decrypted: {}", join(&paths)))),
            Ok(_) => {}
            Err(e) => {
                println!(
                    "{}",
                    yellow_out(&format!(
                        "the listed files stay encrypted in the working directory: {e}\n  then run again: gitz init"
                    ))
                );
                return Ok(1);
            }
        }
    }

    // GITZ_ENV: in a clone made before "gitz init" these files have encrypted values
    match crate::envcmd::decrypt_working(&repo) {
        Ok(paths) if !paths.is_empty() => println!("{}", green_out(&format!("decrypted (the values): {}", join(&paths)))),
        Ok(_) => {}
        Err(e) => {
            println!(
                "{}",
                yellow_out(&format!(
                    "the files of GITZ_ENV stay with encrypted values in the working directory: {e}\n  then run again: gitz init"
                ))
            );
            return Ok(1);
        }
    }

    println!("{}", green_out("gitz is ready in this repository."));
    if list.is_empty() {
        println!("next: gitz add <file or directory>...");
    }
    if env(ENV_KEY).is_none() {
        println!("{}", yellow_out(&format!("{}", crypto::undefined())));
    }
    Ok(0)
}

// ------------------------------------------------------------------------- add / remove

// "." and ".." resolved without touching the disk
fn normalize(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for c in path.components() {
        match c {
            Component::CurDir => {}
            Component::ParentDir => {
                out.pop();
            }
            other => out.push(other.as_os_str()),
        }
    }
    out
}

// an argument (relative to the current directory, or absolute) -> path relative to the root of the repository
pub fn in_repo(repo: &Repo, cwd: &Path, arg: &str) -> Result<String, String> {
    let absolute = normalize(&cwd.join(arg));
    let root = fs::canonicalize(&repo.root).unwrap_or_else(|_| repo.root.clone());
    // the directory of the file is resolved (symlinks), the file itself is not: it may be gone
    let resolved = match (absolute.parent(), absolute.file_name()) {
        (Some(dir), Some(name)) => fs::canonicalize(dir).map(|d| d.join(name)).unwrap_or(absolute.clone()),
        _ => fs::canonicalize(&absolute).unwrap_or(absolute.clone()),
    };
    let relative = resolved
        .strip_prefix(&root)
        .map_err(|_| format!(">{arg}< is not inside this repository (>{}<)", root.display()))?;
    relative
        .to_str()
        .map(str::to_string)
        .ok_or_else(|| format!(">{arg}<: the path is not valid UTF-8"))
}

fn read_config(repo: &Repo) -> Result<String, String> {
    let file = repo.root.join(CONFIG);
    fs::read_to_string(&file).map_err(|e| format!("can't read >{}<: {e}", file.display()))
}

/**
 * A symbolic link is never put on the list: git stores the link itself (the path it points
 * to), not the file behind it, and git runs no filter on a link, so there is nothing gitz
 * could encrypt. The link is skipped and that is said, with what it points to.
 * path: relative to the root of the repository. true: it is a link (and the line was printed).
 */
fn skipped_link(repo: &Repo, path: &str) -> bool {
    let file = repo.root.join(path);
    if !fs::symlink_metadata(&file).is_ok_and(|meta| meta.file_type().is_symlink()) {
        return false;
    }
    let target = fs::read_link(&file).map(|t| t.display().to_string()).unwrap_or_else(|_| "?".to_string());
    // where it leads: inside of this repository (then those files can be added themselves) or not
    let root = fs::canonicalize(&repo.root).unwrap_or_else(|_| repo.root.clone());
    let hint = match fs::canonicalize(&file) {
        Ok(real) => match real.strip_prefix(&root) {
            Ok(inside) if !inside.as_os_str().is_empty() => {
                format!("\n    to encrypt what it points to: gitz add \"{}\"   (from the root of the repository)", inside.display())
            }
            Ok(_) => String::new(),
            Err(_) => "\n    it points outside of this repository: those files are not in this git, gitz can't encrypt them".to_string(),
        },
        Err(_) => "\n    it points to nothing which exists".to_string(),
    };
    println!(
        "{}",
        yellow_out(&format!(
            "skipped, a symbolic link (-> {target}): {path}\n    git stores only the link, there is nothing to encrypt{hint}"
        ))
    );
    true
}

// git add of the paths, also when git thinks they did not change (they go through the filter again)
pub fn restage(repo: &Repo, paths: &[String]) -> Result<(), String> {
    let mut stdin = Vec::new();
    for path in paths {
        stdin.extend_from_slice(path.as_bytes());
        stdin.push(0);
    }
    for extra in [None, Some("--renormalize")] {
        let mut args = vec!["add"];
        args.extend(extra);
        args.extend(["--pathspec-from-file=-", "--pathspec-file-nul", "--"]);
        // paths are taken literally, a * in a file name is not a pattern
        let out = run("git", &[&["--literal-pathspecs"], &args[..]].concat(), Some(&repo.root), Some(&stdin))
            .map_err(|e| format!("can't run git: {e}"))?;
        if !out.success() {
            return Err(format!("git {} failed: {}", args.join(" "), out.stderr_text().trim()));
        }
    }
    Ok(())
}

pub fn add(args: &[String]) -> Result<i32, String> {
    if args.is_empty() || args.iter().any(|a| a.starts_with('-')) {
        return Err("usage: gitz add <file or directory>...".to_string());
    }
    let repo = Repo::find()?;
    let key = crypto::env_key()?;
    crypto::check_agent(&key)?;
    let cwd = std::env::current_dir().map_err(|e| format!("can't read the current directory: {e}"))?;

    preflight(&repo)?;
    if create_config(&repo)? {
        println!("created {CONFIG} (the list of encrypted files)");
    }
    let listed = config::load(&repo.root)?.unwrap_or_default();

    // every argument -> files
    let mut found: Vec<String> = Vec::new();
    let mut links = 0;
    for arg in args {
        let path = in_repo(&repo, &cwd, arg)?;
        let absolute = repo.root.join(&path);
        // a symbolic link is never followed, whatever it points to: looked at before anything else
        if skipped_link(&repo, &path) {
            links += 1;
        } else if absolute.is_dir() {
            // tracked + new files, without what git ignores
            let spec = if path.is_empty() { ".".to_string() } else { path.clone() };
            let entries = repo.names(&["--literal-pathspecs", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", &spec])?;
            let mut files = Vec::new();
            let mut links_here = 0;
            for entry in entries {
                if skipped_link(&repo, &entry) {
                    links_here += 1;
                } else if entry != CONFIG && repo.root.join(&entry).is_file() {
                    files.push(entry);
                }
            }
            if files.is_empty() && links_here == 0 {
                return Err(format!("directory >{arg}< has no files to add (ignored files are skipped)"));
            }
            links += links_here;
            found.extend(files);
        } else if absolute.is_file() {
            if repo.ok(&["check-ignore", "-q", "--", &path]) && !repo.index()?.contains_key(&path) {
                return Err(format!(">{arg}< is ignored by git (.gitignore): it is never committed, there is nothing to encrypt"));
            }
            found.push(path);
        } else {
            return Err(format!(">{arg}< is not an existing file or directory"));
        }
    }

    let mut new: Vec<String> = Vec::new();
    for path in found {
        config::valid(&path)?;
        if listed.contains(&path) {
            println!("already on the list: {path}");
        } else if !new.contains(&path) {
            new.push(path);
        }
    }
    if new.is_empty() {
        println!("nothing to add{}", if links > 0 { " (symbolic links are skipped)" } else { "" });
        return Ok(0);
    }

    // which of them git already has plain: said at the end
    let mut checker = Checker::new(&repo)?;
    let mut in_history = Vec::new();
    for path in &new {
        if checker.blob(&format!("HEAD:{path}"))?.is_some_and(|content| !crypto::is_encrypted(&content)) {
            in_history.push(path.clone());
        }
    }
    drop(checker);

    let before = read_config(&repo)?;
    let text = config::add(&before, &new)?;
    write_atomic(&repo.root.join(CONFIG), text.as_bytes())?;

    // all or nothing: when the clone can't be connected with gitz, the list is as it was
    if let Err(e) = after_list_change(&repo, &new, &[]) {
        write_atomic(&repo.root.join(CONFIG), before.as_bytes())?;
        if let Ok(Some(list)) = config::load(&repo.root) {
            let _ = repo.write_attributes(&list);
        }
        return Err(format!("{e}\n  nothing was added: {CONFIG} is as it was"));
    }

    for path in &new {
        println!("{}", green_out(&format!("added to {CONFIG}: {path}")));
    }
    println!(
        "nothing was staged, that is yours to do: git add {CONFIG} and the added files (git encrypts a listed file when it is staged)"
    );
    if !in_history.is_empty() {
        println!(
            "{}",
            yellow_out(&format!(
                "warning: already committed PLAIN before, and it stays in the history of git: {}\n  encryption protects only the commits from now on: change the secrets which are in these files",
                join(&in_history)
            ))
        );
    }

    // the event of the user, when it is defined: its exit code is the exit code of "gitz add"
    if let Some(code) = crate::events::add(&repo.root, &new)? {
        if code != 0 {
            eprintln!(
                "{}",
                crate::util::red(&format!(
                    "gitz: the command of {} ended with exit code {code}: that is the exit code of gitz add (the files stay added to {CONFIG})",
                    crate::events::ENV_ADD
                ))
            );
        }
        return Ok(code);
    }
    Ok(0)
}

/**
 * gitz add and gitz remove change only gitz.sh: NOTHING IS STAGED, what goes into a commit is
 * the decision of the user. This is everything else which has to follow the new list:
 *
 *   - the paths which "gitz remove" allows to be stored plain again (.git/gitz/allow-plain)
 *   - the connection of this clone with gitz, and the attributes of the listed files
 *   - the files whose state changed (added / removed) and which git already tracks get a new
 *     modification time. Their content is not touched. Without it git would not look at them
 *     again (a file which didn't change is "not modified" for git, whatever the filter would
 *     do with it now), "git status" would show nothing, and "git add <file>" would do nothing.
 *     With it "git status" shows them as modified and a plain "git add" stages them the new
 *     way: encrypted after gitz add, plain after gitz remove.
 */
fn after_list_change(repo: &Repo, added: &[String], removed: &[String]) -> Result<(), String> {
    let list = config::load(&repo.root)?.unwrap_or_default();

    let mut allowed = repo.allowed_plain();
    let before = allowed.clone();
    // a path which comes back to the list loses its permission to be stored plain
    allowed.retain(|path| !added.contains(path));
    // the filter refuses "stored encrypted, not listed" for everything but these
    allowed.extend(removed.iter().cloned());
    if allowed != before {
        repo.set_allowed_plain(&allowed)?;
    }

    for line in connect(repo, &list)? {
        println!("{line}");
    }

    let index = repo.index()?;
    for path in added.iter().chain(removed) {
        if !index.contains_key(path) {
            continue;
        }
        if let Ok(file) = fs::OpenOptions::new().write(true).open(repo.root.join(path)) {
            let _ = file.set_modified(std::time::SystemTime::now());
        }
    }
    Ok(())
}

pub fn remove(args: &[String]) -> Result<i32, String> {
    if args.is_empty() || args.iter().any(|a| a.starts_with('-')) {
        return Err("usage: gitz remove <file>...".to_string());
    }
    let repo = Repo::find()?;
    let cwd = std::env::current_dir().map_err(|e| format!("can't read the current directory: {e}"))?;
    let listed = config::load(&repo.root)?.ok_or_else(|| format!("there is no {CONFIG} in this repository"))?;

    let mut paths = Vec::new();
    for arg in args {
        // as written in the list first: the file itself may be gone
        let path = if listed.contains(arg) { arg.clone() } else { in_repo(&repo, &cwd, arg)? };
        if !listed.contains(&path) {
            return Err(format!(">{path}< is not on the list of {CONFIG}"));
        }
        if !paths.contains(&path) {
            paths.push(path);
        }
    }

    let before = read_config(&repo)?;
    let text = config::remove(&before, &paths)?;
    write_atomic(&repo.root.join(CONFIG), text.as_bytes())?;

    if let Err(e) = after_list_change(&repo, &[], &paths) {
        write_atomic(&repo.root.join(CONFIG), before.as_bytes())?;
        return Err(format!("{e}\n  nothing was removed: {CONFIG} is as it was"));
    }

    for path in &paths {
        if repo.root.join(path).is_file() {
            println!("{}", yellow_out(&format!("removed from {CONFIG}: {path}")));
        } else {
            println!("removed from {CONFIG} (the file doesn't exist): {path}");
        }
    }
    println!(
        "nothing was staged, that is yours to do: git add {CONFIG} and the removed files (git stores them PLAIN from that commit on, the older commits keep the encrypted versions)"
    );
    Ok(0)
}

// ------------------------------------------------------------------------- status

fn mark(ok: bool) -> String {
    if ok {
        green_out("ok  ")
    } else {
        red_out("FAIL")
    }
}

// how one stored version of a listed file looks, and whether it is a problem
fn stored_state(keys: Option<&Vec<String>>, present: bool, mine: Option<&str>) -> (String, bool) {
    match (present, keys) {
        (false, _) => ("-".to_string(), true),
        (true, None) => (red_out("PLAIN"), false),
        (true, Some(keys)) => {
            let ok = mine.is_none_or(|mine| keys.iter().any(|k| k == mine));
            let text = format!("encrypted [{}]", keys.join(", "));
            (if ok { text } else { format!("{text} {}", red_out("(not the key of GITZ_SSH_KEY)")) }, ok)
        }
    }
}

// the "gitz" which git will start: the first one in PATH
fn gitz_of_path() -> Option<PathBuf> {
    std::env::var_os("PATH").and_then(|paths| {
        std::env::split_paths(&paths)
            .map(|dir| dir.join("gitz"))
            .find(|file| file.is_file())
    })
}

// what each setting of .git/config is for
fn purpose(key: &str) -> &'static str {
    match key {
        "filter.gitz.process" => "git sends every file through it: git add (clean), checkout / pull (smudge)",
        "filter.gitz.clean" => "the same for one file, used only without the process above",
        "filter.gitz.smudge" => "the same for one file, used only without the process above",
        "filter.gitz.required" => "git fails when gitz fails, it never continues without it",
        "diff.gitz.textconv" => "git diff / git log -p of a listed file show plain text",
        "merge.gitz.name" => "the name of the merge driver",
        "merge.gitz.driver" => "merges of a listed file work on plain text",
        _ => "",
    }
}

/**
 * The part of "gitz status" which shows, as it really is on the disk, everything which
 * connects this clone with gitz. Nothing is summarized: the values git has, the lines of the
 * attributes file, the hooks, and what git itself answers for every listed file.
 * Returns false when something of it is wrong.
 */
fn connection(repo: &Repo, list: &[String]) -> bool {
    let mut fine = true;
    let wrong = |text: &str| red_out(text);

    println!();
    println!("how this clone is connected with git (written by \"gitz init\", all of it inside this repository):");
    println!("  \"gitz init\" is run once in every clone, right after git clone: nothing of this comes with a clone.");
    println!("  Which files are encrypted is decided only by {CONFIG} (committed, the source of truth): what is below is derived from it.");

    println!();
    match gitz_of_path() {
        Some(file) => println!("  the gitz which git starts (the first one in PATH)\n      {}", file.display()),
        None => println!("  the gitz which git starts (the first one in PATH)\n      {}", wrong("NOT FOUND in PATH")),
    }

    println!();
    println!("  {}", repo.git_path("config").map(|p| p.display().to_string()).unwrap_or_else(|_| ".git/config".to_string()));
    let width = SETTINGS.iter().map(|(key, _)| key.len()).max().unwrap_or(0);
    let values = SETTINGS.iter().map(|(_, value)| value.len()).max().unwrap_or(0);
    for (key, expected) in SETTINGS {
        match repo.setting(key) {
            Some(value) if value == expected => println!("      {key:<width$} = {value:<values$}   {}", purpose(key)),
            Some(value) => {
                fine = false;
                println!("      {key:<width$} = {value}   {}", wrong(&format!("EXPECTED: {expected}  ->  gitz init")));
            }
            None => {
                fine = false;
                println!("      {key:<width$}   {}", wrong(&format!("NOT SET, expected: {expected}  ->  gitz init")));
            }
        }
    }

    println!();
    let (file, block) = repo.attributes_block();
    println!("  {}   (which files git gives to which filter / diff / merge)", file.display());
    match block {
        Some(lines) => {
            for line in &lines {
                println!("      {line}");
            }
            if !lines.iter().any(|l| l == "* filter=gitz") {
                fine = false;
                println!("      {}", wrong("the line \"* filter=gitz\" is missing: git doesn't call the filter  ->  gitz init"));
            }
        }
        None => {
            fine = false;
            println!("      {}", wrong("no block of gitz: git doesn't call the filter  ->  gitz init"));
        }
    }

    println!();
    let (dir, hooks) = repo.hooks_state();
    println!("  {}   (the hooks git runs)", dir.display());
    for (name, state, chained) in hooks {
        let about = match name.as_str() {
            "pre-commit" => "stops a commit with a listed file stored plain",
            "pre-push" => "stops a push with a listed file stored plain in any pushed commit",
            _ => "after a checkout / pull: refreshes the attributes, says what was decrypted",
        };
        let before = if chained { format!("   (first: {name}.pre-gitz, the hook which was here before)") } else { String::new() };
        if state == "gitz" {
            println!("      {name:<14} gitz hook {name:<14} {about}{before}");
        } else {
            fine = false;
            println!("      {name:<14} {}", wrong(&format!("{}  ->  gitz init", state.to_uppercase())));
        }
    }

    let allowed = repo.allowed_plain();
    if !allowed.is_empty() {
        let mut paths: Vec<String> = allowed.into_iter().collect();
        paths.sort();
        println!();
        println!("  .git/gitz/allow-plain   (taken off the list with \"gitz remove\": may be stored plain)");
        for path in paths {
            println!("      {path}");
        }
    }

    if !list.is_empty() {
        println!();
        println!("  what git answers for the listed files (git check-attr filter diff merge)");
        match repo.attributes_of(list) {
            Ok(map) => {
                let width = list.iter().map(|p| p.len()).max().unwrap_or(0);
                for path in list {
                    let [filter, diff, merge] = map.get(path).cloned().unwrap_or_else(|| std::array::from_fn(|_| "unspecified".to_string()));
                    let text = format!("filter={filter} diff={diff} merge={merge}");
                    if filter == "gitz" {
                        println!("      {path:<width$}   {text}");
                    } else {
                        fine = false;
                        println!("      {path:<width$}   {text}   {}", wrong("NOT ENCRYPTED by git add  ->  gitz init"));
                    }
                }
            }
            Err(e) => {
                fine = false;
                println!("      {}", wrong(&e));
            }
        }
    }

    println!();
    let outside = repo.outside_settings();
    if outside.is_empty() {
        println!("  outside of this repository (global and system git config): nothing of gitz");
    } else {
        println!("  outside of this repository (global and system git config):");
        for line in outside {
            println!("      {line}");
        }
    }
    fine
}

pub fn status(args: &[String]) -> Result<i32, String> {
    if !args.is_empty() {
        return Err("usage: gitz status   (no arguments)".to_string());
    }
    let repo = Repo::find()?;
    let mut fine = true;
    let line = |ok: bool, text: String| {
        println!("{} {text}", mark(ok));
        ok
    };

    // --- the health lines
    let list = match config::load(&repo.root) {
        Ok(Some(list)) => {
            line(true, format!("{CONFIG}: {} file(s) listed", list.len()));
            list
        }
        Ok(None) => {
            line(true, format!("{CONFIG}: not here, gitz does nothing in this repository (to start: gitz init)"));
            Vec::new()
        }
        Err(e) => {
            fine = line(false, e) && fine;
            Vec::new()
        }
    };

    let key: Option<KeyRef> = match crypto::env_key() {
        Ok(key) => {
            line(true, format!("{ENV_KEY}: {} ({})", key.file.clone().unwrap_or_else(|| "a fingerprint".to_string()), key.fingerprint));
            match crypto::check_agent(&key) {
                Ok(()) => {
                    line(true, "ssh-agent: the key is loaded, a signature was made".to_string());
                }
                Err(e) => fine = line(false, format!("ssh-agent: {e}")) && fine,
            }
            // about the next restart, not about now: it doesn't change the exit code
            if env(crate::login::ENV_CHECK).as_deref() != Some("false") {
                for text in crate::login::report(&key) {
                    println!("{text}");
                }
            }
            Some(key)
        }
        Err(e) => {
            fine = line(false, e) && fine;
            None
        }
    };

    let missing = repo.missing_settings();
    let hooks = repo.missing_hooks();
    if missing.is_empty() && repo.has_filter_for_all() {
        line(true, "filters: defined in .git/config, \"* filter=gitz\" in .git/info/attributes".to_string());
    } else {
        fine = line(false, "filters: not set up in this clone, nothing is encrypted or decrypted here  ->  gitz init".to_string()) && fine;
    }
    if hooks.is_empty() {
        line(true, "hooks: pre-commit, pre-push, post-checkout, post-merge".to_string());
    } else {
        fine = line(false, format!("hooks: missing {}  ->  gitz init", join(&hooks))) && fine;
    }
    // not an error (the line above says whether the hooks are there): it doesn't change the exit code
    if let Some((value, origin)) = repo.hooks_path_setting() {
        println!("{} core.hooksPath is set to >{value}< (in {origin}): git takes the hooks from there, not from .git/hooks", yellow_out("warn"));
    }
    match gitz_in_path() {
        Ok(()) => {}
        Err(_) => fine = line(false, "command gitz is not in PATH: git can't start the filters and the hooks".to_string()) && fine,
    }

    fine = connection(&repo, &list) && fine;

    // the files of GITZ_ENV, on the same four levels as the listed files below
    fine = crate::envcmd::status(&repo) && fine;

    if list.is_empty() {
        return Ok(if fine { 0 } else { 1 });
    }

    // --- the files
    let mut checker = Checker::new(&repo)?;
    let mine = key.as_ref().map(|k| k.fingerprint.as_str());
    let upstream = repo.git(&["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"]).ok();
    let mut snapshots: Vec<(String, Option<HashMap<String, String>>)> = vec![
        ("staged".to_string(), Some(repo.index()?)),
        ("last commit".to_string(), repo.tree("HEAD")?),
    ];
    if let Some(upstream) = &upstream {
        snapshots.push((format!("remote ({upstream})"), repo.tree(upstream)?));
    }

    println!();
    for path in &list {
        println!("{path}");
        let local = fs::read(repo.root.join(path));
        match &local {
            Ok(content) if crypto::is_encrypted(content) => {
                fine = false;
                println!("    {:<24} {}", "working directory", red_out("ENCRYPTED, not decrypted here  ->  gitz init"));
            }
            Ok(_) => println!("    {:<24} plain", "working directory"),
            Err(_) => println!("    {:<24} -", "working directory"),
        }
        for (name, files) in &snapshots {
            let Some(files) = files else {
                println!("    {name:<24} -");
                continue;
            };
            let keys = match files.get(path) {
                Some(id) => checker.blob(id)?.and_then(|content| crypto::slots(&content)),
                None => None,
            };
            let (text, ok) = stored_state(keys.as_ref(), files.contains_key(path), mine);
            fine = fine && ok;
            println!("    {name:<24} {text}");
        }
    }

    println!();
    match &key {
        Some(key) => {
            println!("fingerprint of the key of {ENV_KEY}, to compare with the list above:");
            println!("    {}", key.fingerprint_command());
        }
        None => println!("fingerprints of the keys in the ssh-agent, to compare with the list above:\n    ssh-add -l"),
    }
    Ok(if fine { 0 } else { 1 })
}

// ------------------------------------------------------------------------- rekey

pub fn rekey(args: &[String]) -> Result<i32, String> {
    let rewrap = args.iter().any(|a| a == "--rewrap-only");
    let values: Vec<&String> = args.iter().filter(|a| *a != "--rewrap-only").collect();
    let [value] = values[..] else {
        return Err("usage: gitz rekey <new key> [--rewrap-only]\n  <new key>: the path of its private or public key file, or its fingerprint (SHA256:...); loaded in the ssh-agent like the current one".to_string());
    };
    if value.starts_with('-') {
        return Err(format!("unknown option >{value}< (gitz rekey <new key> [--rewrap-only])"));
    }
    let repo = Repo::find()?;
    let old = crypto::env_key()?;
    let new = crypto::key_from("<new key>", value)?;
    if old.fingerprint == new.fingerprint {
        return Err(format!("the new key is the key of {ENV_KEY} ({}): nothing to do", old.fingerprint));
    }
    crypto::check_agent(&old)?;
    crypto::check_agent(&new)?;

    let list = config::load(&repo.root)?.unwrap_or_default();
    let env_files = config::load_env(&repo.root)?.files;
    if list.is_empty() && env_files.is_empty() {
        return Err(format!("nothing is listed in {CONFIG}"));
    }

    // the staged versions are rewritten: path -> (mode, id)
    let mut entries: HashMap<String, (String, String)> = HashMap::new();
    for entry in repo.names(&["ls-files", "-s", "-z"])? {
        let Some((meta, path)) = entry.split_once('\t') else { continue };
        let parts: Vec<&str> = meta.split(' ').collect();
        if let [mode, id, "0"] = parts[..] {
            entries.insert(path.to_string(), (mode.to_string(), id.to_string()));
        }
    }

    // everything is prepared first: one file which can't be opened and nothing is changed
    let mut checker = Checker::new(&repo)?;
    let mut prepared: Vec<(String, String, Vec<u8>)> = Vec::new();
    let mut skipped = Vec::new();
    for path in &list {
        let Some((mode, id)) = entries.get(path) else {
            skipped.push(format!("{path} (not in git)"));
            continue;
        };
        let content = checker.blob(id)?.unwrap_or_default();
        if !crypto::is_encrypted(&content) {
            return Err(format!(">{path}< is staged PLAIN, encrypt it first: git add --renormalize -- \"{path}\""));
        }
        if crypto::slots(&content).is_some_and(|keys| keys == vec![new.fingerprint.clone()]) {
            skipped.push(format!("{path} (already for the new key)"));
            continue;
        }
        let rekeyed = crypto::rekey(&content, &old, &new, rewrap).map_err(|e| format!(">{path}<: {e}"))?;
        prepared.push((path.clone(), mode.clone(), rekeyed));
    }
    drop(checker);

    // GITZ_ENV: the stored values, opened with the old key and encrypted with the new one
    let (env_prepared, env_skipped) = crate::envcmd::rekey(&repo, &old, &new, &entries)?;
    prepared.extend(env_prepared);
    skipped.extend(env_skipped);

    let mut seen = HashSet::new();
    for (path, mode, content) in &prepared {
        let id = String::from_utf8_lossy(&repo.git_stdin(&["hash-object", "-w", "--stdin"], content)?).trim().to_string();
        repo.git(&["update-index", "--cacheinfo", &format!("{mode},{id},{path}")])?;
        seen.insert(path.clone());
        println!("{}", green_out(&format!("rekeyed, staged: {path}")));
    }
    for line in &skipped {
        println!("skipped: {line}");
    }
    if prepared.is_empty() {
        println!("nothing to rekey");
        return Ok(0);
    }

    println!();
    println!("old key: {}", old.fingerprint);
    println!("new key: {}", new.fingerprint);
    if rewrap {
        println!("--rewrap-only: only the key lines changed. Whoever had the old key still has the data key of these files.");
    }
    println!();
    println!("The staged versions are for the new key now, the working directory was not touched.");
    println!("Next, in this order (git can't read the staged files with the old key any more):");
    println!("    export {ENV_KEY}=\"{value}\"       (and in the startup file of your shell)");
    println!("    git commit -m \"gitz rekey\"");
    println!("    git push");
    println!("The older commits can still be opened with the old key: if it leaked, change the secrets in the files too.");
    Ok(0)
}
