/**
 * A file with env vars for one repository: what is written there wins over what is exported
 * in the shell. So a variable of gitz exported for every repository (~/.zshrc) can be
 * overridden, or switched off, in one of them.
 *
 * Looked for at the very beginning of every start of gitz (also the ones git makes: the
 * filter, the hooks), in the repository of the current directory:
 *
 *   1. <root>/.git/.env     never cloned, never pushed: local to this clone
 *   2. <root>/.env          only when there is no .git/.env
 *
 * The first one which exists is read, the other one is not looked at. Outside of a
 * repository: .env of the current directory.
 *
 *   # comment
 *   GITZ_SSH_KEY="${HOME}/.ssh/other"        <- NOT expanded: gitz reads the file, no shell does
 *   GITZ_SSH_KEY=~/.ssh/other                   (a ~/ at the beginning of a path is understood by gitz)
 *   export GITZ_EVENT_ADD="/bin/bash shell/GITZ_EVENT_ADD.sh"
 *   GITZ_EVENT_ADD=                             an empty value: not defined (switched off here)
 *
 * Only the variables gitz itself reads, and every other variable whose name starts with
 * GITZ_ (for the commands gitz starts, like the one of GITZ_EVENT_ADD), are taken. Everything
 * else in the file is ignored (the .env of a project is normally full of things which are not
 * for gitz).
 *
 * <root>/.env is NOT read when git tracks it: a file which comes with a clone must not be able
 * to define GITZ_EVENT_ADD, a command which gitz would then run on this machine. .git/.env is
 * always local, it has no such rule.
 */
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use crate::util::run;

pub struct Loaded {
    // the file which was read
    pub file: Option<PathBuf>,
    // how that file is called in --help: ".git/.env" or ".env"
    pub label: Option<&'static str>,
    // name -> value, of the variables of gitz found in it (in the order of the file)
    pub values: Vec<(String, String)>,
    // name -> what the shell had before the file was applied (None: not defined there)
    shell: HashMap<String, Option<String>>,
    // a file which was found but not used, and why
    pub refused: Option<String>,
}

static LOADED: OnceLock<Loaded> = OnceLock::new();

pub fn loaded() -> &'static Loaded {
    LOADED.get_or_init(|| Loaded {
        file: None,
        label: None,
        values: Vec::new(),
        shell: HashMap::new(),
        refused: None,
    })
}

// what the shell gitz was started from defines, whatever the env file says (empty: not defined)
pub fn shell_value(name: &str) -> Option<String> {
    let value = match loaded().shell.get(name) {
        Some(value) => value.clone(),
        None => std::env::var(name).ok(),
    };
    value.map(|v| v.trim().to_string()).filter(|v| !v.is_empty())
}

// what the env file defines for the variable (Some(""): defined empty there = switched off)
pub fn file_value(name: &str) -> Option<String> {
    loaded().values.iter().rev().find(|(n, _)| n == name).map(|(_, v)| v.clone())
}

// one line of the file -> (name, value)
fn parse_line(line: &str) -> Option<(String, String)> {
    let line = line.trim();
    if line.is_empty() || line.starts_with('#') {
        return None;
    }
    let line = line.strip_prefix("export ").map(str::trim_start).unwrap_or(line);
    let (name, value) = line.split_once('=')?;
    let name = name.trim();
    if name.is_empty() || !name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_') {
        return None;
    }
    let value = value.trim();
    let value = if value.len() >= 2 && value.starts_with('"') && value.ends_with('"') {
        // \" and \\ inside double quotes, nothing else is special: no shell reads this file
        let inner = &value[1..value.len() - 1];
        let mut out = String::new();
        let mut chars = inner.chars().peekable();
        while let Some(c) = chars.next() {
            if c == '\\' && matches!(chars.peek(), Some('"') | Some('\\')) {
                out.push(chars.next().unwrap_or('\\'));
            } else {
                out.push(c);
            }
        }
        out
    } else if value.len() >= 2 && value.starts_with('\'') && value.ends_with('\'') {
        value[1..value.len() - 1].to_string()
    } else {
        // without quotes: a comment after the value is not a part of it
        match value.find(" #") {
            Some(at) => value[..at].trim_end().to_string(),
            None => value.to_string(),
        }
    };
    Some((name.to_string(), value))
}

/**
 * names: the variables gitz reads. Taken as well: every other variable which starts with
 * GITZ_. gitz doesn't read those, but the command of an event does (GITZ_IGNORE_FILES and
 * GITZ_EXTENSIONS of shell/GITZ_EVENT_ADD.sh): from the env file they reach it like the rest.
 */
pub fn parse(text: &str, names: &[&str]) -> Vec<(String, String)> {
    text.lines()
        .filter_map(parse_line)
        .filter(|(name, _)| names.contains(&name.as_str()) || name.starts_with("GITZ_"))
        .collect()
}

// (root of the working directory, its git directory), found without starting git.
// Like git, it doesn't look into the directories of GIT_CEILING_DIRECTORIES and above them.
fn repository(from: &Path) -> Option<(PathBuf, PathBuf)> {
    let ceilings: Vec<PathBuf> = std::env::var_os("GIT_CEILING_DIRECTORIES")
        .map(|value| std::env::split_paths(&value).filter(|p| !p.as_os_str().is_empty()).collect())
        .unwrap_or_default();
    let mut dir = Some(from);
    while let Some(current) = dir {
        if ceilings.iter().any(|ceiling| ceiling == current) {
            return None;
        }
        let dot_git = current.join(".git");
        if dot_git.is_dir() {
            return Some((current.to_path_buf(), dot_git));
        }
        // a linked worktree or a submodule: .git is a file "gitdir: <path>"
        if dot_git.is_file() {
            let text = fs::read_to_string(&dot_git).ok()?;
            let path = text.lines().find_map(|l| l.strip_prefix("gitdir:"))?.trim();
            let git_dir = if Path::new(path).is_absolute() { PathBuf::from(path) } else { current.join(path) };
            return Some((current.to_path_buf(), git_dir));
        }
        dir = current.parent();
    }
    None
}

fn tracked(root: &Path, name: &str) -> bool {
    run("git", &["ls-files", "--error-unmatch", "--", name], Some(root), None)
        .map(|out| out.success())
        .unwrap_or(false)
}

/**
 * Called once, the first thing gitz does. names: the variables gitz reads.
 * After it std::env has the values of the file on top of the ones of the shell.
 */
pub fn load(names: &[&str]) {
    let mut loaded = Loaded {
        file: None,
        label: None,
        values: Vec::new(),
        shell: HashMap::new(),
        refused: None,
    };
    let Ok(cwd) = std::env::current_dir() else {
        let _ = LOADED.set(loaded);
        return;
    };

    let candidates: Vec<(PathBuf, Option<PathBuf>, &'static str)> = match repository(&cwd) {
        // (the file, the root when git has to be asked whether it tracks the file, its name in --help)
        Some((root, git_dir)) => vec![(git_dir.join(".env"), None, ".git/.env"), (root.join(".env"), Some(root), ".env")],
        None => vec![(cwd.join(".env"), None, ".env")],
    };

    for (file, root, label) in candidates {
        let Ok(text) = fs::read_to_string(&file) else { continue };
        let values = parse(&text, names);
        // the first file which exists is the one, also when nothing in it is for gitz
        if let Some(root) = root {
            if !values.is_empty() && tracked(&root, ".env") {
                loaded.refused = Some(format!(
                    "{} is tracked by git: it is NOT read (a file which comes with a clone must not configure gitz). Use .git/.env",
                    file.display()
                ));
                break;
            }
        }
        for (name, value) in &values {
            loaded.shell.entry(name.clone()).or_insert_with(|| std::env::var(name).ok());
            // the only place where gitz changes its own environment, before any thread exists
            std::env::set_var(name, value);
        }
        loaded.file = Some(file);
        loaded.label = Some(label);
        loaded.values = values;
        break;
    }
    let _ = LOADED.set(loaded);
}

/**
 * "<file> found and imported: A, B": the line every command of the user starts with when an
 * env file changed something. None: no env file, or one without any variable of gitz (the
 * .env of a project is usually about other things: not worth a line at every command).
 */
pub fn summary() -> Option<String> {
    let loaded = loaded();
    let file = loaded.file.as_ref()?;
    let mut names: Vec<&str> = Vec::new();
    for (name, _) in &loaded.values {
        if !names.contains(&name.as_str()) {
            names.push(name);
        }
    }
    if names.is_empty() {
        return None;
    }
    Some(format!("{} found and imported: {}", file.display(), names.join(", ")))
}

// the same for "gitz --env" and "gitz --help", which also say when nothing was found
pub fn describe() -> String {
    let loaded = loaded();
    match (summary(), &loaded.refused, &loaded.file) {
        (Some(summary), _, _) => summary,
        (None, Some(refused), _) => refused.clone(),
        (None, None, Some(file)) => format!("{} found, nothing in it is a variable of gitz", file.display()),
        (None, None, None) => "no env file (.git/.env, .env): only what the shell defines".to_string(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses() {
        let text = "# comment\n\nGITZ_A=plain value # a comment\nexport GITZ_B=\"with \\\"quotes\\\" and $HOME\"\nGITZ_C='single # not a comment'\nGITZ_D=\nOTHER=1\nnot a line\n  GITZ_A = second \n";
        // GITZ_A..D are taken because of their prefix, the list is for names without it
        let names = ["SSH_AUTH_SOCK"];
        assert_eq!(
            parse(text, &names),
            vec![
                ("GITZ_A".to_string(), "plain value".to_string()),
                ("GITZ_B".to_string(), "with \"quotes\" and $HOME".to_string()),
                ("GITZ_C".to_string(), "single # not a comment".to_string()),
                ("GITZ_D".to_string(), String::new()),
                ("GITZ_A".to_string(), "second".to_string()),
            ]
        );
    }
}
