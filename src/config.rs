/**
 * gitz.sh: the list of files of the repository which are stored encrypted.
 *
 *   #!/bin/bash
 *
 *   GITZ_LIST=(
 *       ".env"
 *       # comment between elements
 *       "config/with space.json"
 *   )
 *
 * It lies in the root of the repository and is committed. It has the syntax of a shell script
 * (other scripts can source it), but gitz READS it and never executes it: the filter of gitz
 * runs in every git command of every clone, a committed file which is executed there would be
 * a way to run any code on the machine of everybody who pulls. So only this is understood:
 *
 *   - one line "GITZ_LIST=(", then one element in each line, then a line ")"
 *   - an element: "in double quotes", 'in single quotes' or a bare word. No variables, no
 *     command substitution
 *   - empty lines and lines starting with # between the elements; a # comment after an element
 *   - everything outside the list is ignored
 *
 * An element is the path of a FILE (never a directory), relative to the root of the repository.
 *
 * Optional, read the same way (never executed), anywhere outside of GITZ_LIST:
 *
 *   GITZ_ENV=(
 *       ".env::.env.enc"
 *       "config/prod.env::config/prod.env.enc"
 *   )
 *   GITZ_MASK="ENCODEMASK"
 *
 *   - GITZ_ENV: pairs "plain file::encrypted file" for "gitz encrypt" / "gitz decrypt"
 *     (envcrypt.rs): the left file stays on this machine, the right one has the same
 *     content with the values encrypted and is what gets committed. The same rules for an
 *     element as in GITZ_LIST, both paths relative to the root of the repository
 *   - GITZ_MASK: the name of the variable of the env file which holds the mask (which
 *     variables are encrypted). No such line: ENCODEMASK
 */
use std::collections::HashSet;
use std::fs;
use std::path::{Component, Path};

pub const CONFIG: &str = "gitz.sh";
const LIST: &str = "GITZ_LIST";
const ENV: &str = "GITZ_ENV";
const MASK: &str = "GITZ_MASK";
// between the two files of an element of GITZ_ENV
const PAIR: &str = "::";

// one element of GITZ_ENV
#[derive(Clone, Debug, PartialEq)]
pub struct EnvPair {
    // the file with plain values: stays in the working directory
    pub plain: String,
    // the same file with the values encrypted: the one which is committed
    pub encrypted: String,
}

// GITZ_ENV and GITZ_MASK of gitz.sh
#[derive(Clone, Debug, PartialEq)]
pub struct EnvConfig {
    pub pairs: Vec<EnvPair>,
    // the name of the variable which holds the mask
    pub mask: String,
}

impl Default for EnvConfig {
    fn default() -> Self {
        EnvConfig { pairs: Vec::new(), mask: crate::envcrypt::DEFAULT_MASK.to_string() }
    }
}

pub const TEMPLATE_URL: &str = "https://raw.githubusercontent.com/stopsopa/gitz/main/gitz.template.sh";
pub const ENV_TEMPLATE: &str = "GITZ_TEMPLATE";

// one element of the list written in a line -> (the path, what is after it in the line)
fn word(line: &str) -> Result<(String, &str), String> {
    let mut chars = line.char_indices();
    let Some((_, first)) = chars.next() else {
        return Err("empty element".to_string());
    };
    let mut out = String::new();
    match first {
        '"' => {
            let mut escaped = false;
            for (i, c) in chars {
                if escaped {
                    // what bash does inside double quotes: \ is special only before these four
                    if !matches!(c, '\\' | '"' | '$' | '`') {
                        out.push('\\');
                    }
                    out.push(c);
                    escaped = false;
                    continue;
                }
                match c {
                    '\\' => escaped = true,
                    '"' => return Ok((out, &line[i + 1..])),
                    '$' | '`' => {
                        return Err(format!(
                            "variables and commands (>{c}<) are not supported: gitz reads this file, it doesn't execute it. Write the path as it is (a real $ in a file name: \\$)"
                        ))
                    }
                    _ => out.push(c),
                }
            }
            Err("the closing \" is missing".to_string())
        }
        '\'' => match line[1..].find('\'') {
            Some(end) => Ok((line[1..1 + end].to_string(), &line[end + 2..])),
            None => Err("the closing ' is missing".to_string()),
        },
        _ => {
            let end = line.find(char::is_whitespace).unwrap_or(line.len());
            let bare = &line[..end];
            if let Some(bad) = bare.chars().find(|c| "$`\"'\\*?()[]{};&|<>~!".contains(*c)) {
                return Err(format!(
                    "character >{bad}< in an element without quotes: put the path in double quotes"
                ));
            }
            Ok((bare.to_string(), &line[end..]))
        }
    }
}

// the element of one line inside the list, None: an empty line or a comment
fn element(line: &str) -> Result<Option<String>, String> {
    let trimmed = line.trim();
    if trimmed.is_empty() || trimmed.starts_with('#') {
        return Ok(None);
    }
    let (path, rest) = word(trimmed)?;
    let rest = rest.trim();
    if !rest.is_empty() && !rest.starts_with('#') {
        return Err(format!("one element in one line, found >{rest}< after the first one"));
    }
    Ok(Some(path))
}

// (index of the line "GITZ_LIST=(", index of the line ")")
fn block(lines: &[&str]) -> Result<(usize, usize), String> {
    named_block(lines, LIST)?.ok_or_else(|| format!("there is no line >{LIST}=(<"))
}

/**
 * The list `name` (GITZ_LIST, GITZ_ENV): (index of the line "NAME=(", index of the line ")").
 * Ok(None): the file has no such list.
 */
fn named_block(lines: &[&str], name: &str) -> Result<Option<(usize, usize)>, String> {
    let open_text = format!("{name}=(");
    // GITZ_LIST: the name anywhere in a line outside of its list is refused (as it always was).
    // The other lists: only a line which starts with the name, so a file of GITZ_LIST can
    // have that name in its path ("docs/GITZ_ENV.md")
    let mentions = |trimmed: &str| {
        if name == LIST {
            return trimmed.contains(name);
        }
        let bare = trimmed.strip_prefix("export ").unwrap_or(trimmed).trim_start();
        bare.strip_prefix(name).is_some_and(|rest| rest.starts_with(['=', '+', '[']))
    };
    let mut open = None;
    for (i, line) in lines.iter().enumerate() {
        let trimmed = line.trim();
        if trimmed.starts_with('#') {
            continue;
        }
        if trimmed.starts_with(&open_text) {
            if open.is_some() {
                return Err(format!("line {}: the second {open_text}, there can be only one list", i + 1));
            }
            let rest = trimmed[open_text.len()..].trim();
            if !rest.is_empty() && !rest.starts_with('#') {
                return Err(format!(
                    "line {}: nothing can follow {open_text} in the same line (found >{rest}<): one element in each of the next lines, then a line with )",
                    i + 1
                ));
            }
            open = Some(i);
        } else if mentions(trimmed) && open.is_none_or(|o| block_end(lines, o).is_some_and(|e| i > e)) {
            return Err(format!(
                "line {}: {name} can be defined only once, as {open_text} ... ): gitz reads this file, it doesn't execute it",
                i + 1
            ));
        }
    }
    let Some(open) = open else { return Ok(None) };
    let close = block_end(lines, open).ok_or_else(|| format!("the list which starts in line {} is not closed with a line )", open + 1))?;
    Ok(Some((open, close)))
}

fn block_end(lines: &[&str], open: usize) -> Option<usize> {
    (open + 1..lines.len()).find(|i| lines[*i].trim().starts_with(')'))
}

// path of a listed file: relative, normalized, inside the repository
pub fn valid(path: &str) -> Result<(), String> {
    if path.is_empty() {
        return Err("an empty path".to_string());
    }
    if path.contains('\n') || path.contains('\0') {
        return Err(format!("path >{path:?}< contains a new line"));
    }
    if path.ends_with('/') {
        return Err(format!("path >{path}< is a directory: only files can be listed"));
    }
    if path.contains("//") {
        return Err(format!("path >{path}< contains //"));
    }
    let p = Path::new(path);
    if p.is_absolute() {
        return Err(format!("path >{path}< has to be relative to the root of the repository"));
    }
    for c in p.components() {
        match c {
            Component::Normal(_) => {}
            _ => return Err(format!("path >{path}< must not contain . or .. (write it as git shows it)")),
        }
    }
    if path == CONFIG {
        return Err(format!("{CONFIG} itself can't be on the list: it has to be readable without a key"));
    }
    if path == ".git" || path.starts_with(".git/") {
        return Err(format!("path >{path}< points into .git"));
    }
    Ok(())
}

// content of gitz.sh -> the list
pub fn parse(text: &str) -> Result<Vec<String>, String> {
    let lines: Vec<&str> = text.lines().collect();
    let (open, close) = block(&lines)?;
    let mut list = Vec::new();
    let mut seen = HashSet::new();
    for i in open + 1..close {
        let Some(path) = element(lines[i]).map_err(|e| format!("line {}: {e}", i + 1))? else {
            continue;
        };
        valid(&path).map_err(|e| format!("line {}: {e}", i + 1))?;
        if !seen.insert(path.clone()) {
            return Err(format!("line {}: >{path}< is listed twice", i + 1));
        }
        list.push(path);
    }
    Ok(list)
}

// GITZ_MASK="NAME" -> NAME. No such line: ENCODEMASK
fn mask(lines: &[&str]) -> Result<String, String> {
    let mut found: Option<String> = None;
    for (i, line) in lines.iter().enumerate() {
        let trimmed = line.trim();
        let bare = trimmed.strip_prefix("export ").unwrap_or(trimmed).trim_start();
        let Some(value) = bare.strip_prefix(MASK).and_then(|rest| rest.strip_prefix('=')) else {
            continue;
        };
        if found.is_some() {
            return Err(format!("line {}: {MASK} can be defined only once", i + 1));
        }
        let (name, rest) = word(value).map_err(|e| format!("line {}: {MASK}: {e}", i + 1))?;
        let rest = rest.trim();
        if !rest.is_empty() && !rest.starts_with('#') {
            return Err(format!("line {}: {MASK}: found >{rest}< after the value", i + 1));
        }
        let fine = !name.is_empty() && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_') && !name.starts_with(|c: char| c.is_ascii_digit());
        if !fine {
            return Err(format!(
                "line {}: {MASK}=>{name}< is not the name of a variable (letters, digits, _): it names the variable of the env file which holds the mask",
                i + 1
            ));
        }
        found = Some(name);
    }
    Ok(found.unwrap_or_else(|| crate::envcrypt::DEFAULT_MASK.to_string()))
}

// content of gitz.sh -> GITZ_ENV and GITZ_MASK (a file without them: no pairs, ENCODEMASK)
pub fn parse_env(text: &str) -> Result<EnvConfig, String> {
    let lines: Vec<&str> = text.lines().collect();
    let mask = mask(&lines)?;
    let mut pairs: Vec<EnvPair> = Vec::new();
    let Some((open, close)) = named_block(&lines, ENV)? else {
        return Ok(EnvConfig { pairs, mask });
    };
    // a file is in one pair only, on one side only
    let mut seen = HashSet::new();
    for i in open + 1..close {
        let at = |e: String| format!("line {}: {ENV}: {e}", i + 1);
        let Some(text) = element(lines[i]).map_err(at)? else {
            continue;
        };
        let (plain, encrypted) = text.split_once(PAIR).ok_or_else(|| {
            at(format!(">{text}< is not a pair: \"plain file{PAIR}encrypted file\", e.g. \".env{PAIR}.env.enc\""))
        })?;
        valid(plain).map_err(at)?;
        valid(encrypted).map_err(at)?;
        for path in [plain, encrypted] {
            if !seen.insert(path.to_string()) {
                return Err(at(format!(">{path}< is used twice: a file can be in one pair only, on one side")));
            }
        }
        pairs.push(EnvPair { plain: plain.to_string(), encrypted: encrypted.to_string() });
    }
    Ok(EnvConfig { pairs, mask })
}

/**
 * GITZ_ENV and GITZ_MASK of the gitz.sh of the working directory. No gitz.sh: no pairs.
 */
pub fn load_env(root: &Path) -> Result<EnvConfig, String> {
    let file = root.join(CONFIG);
    match fs::read_to_string(&file) {
        Ok(text) => parse_env(&text).map_err(|e| format!("{CONFIG}: {e}")),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(EnvConfig::default()),
        Err(e) => Err(format!("can't read >{}<: {e}", file.display())),
    }
}

/**
 * The list of the gitz.sh of the working directory.
 * Ok(None): there is no gitz.sh. Err: it is there and it is broken.
 */
pub fn load(root: &Path) -> Result<Option<Vec<String>>, String> {
    let file = root.join(CONFIG);
    let text = match fs::read_to_string(&file) {
        Ok(text) => text,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(format!("can't read >{}<: {e}", file.display())),
    };
    let list = parse(&text).map_err(|e| format!("{CONFIG}: {e}"))?;
    // a broken GITZ_ENV / GITZ_MASK is a broken gitz.sh, said by every command
    parse_env(&text).map_err(|e| format!("{CONFIG}: {e}"))?;
    for path in &list {
        if root.join(path).is_dir() {
            return Err(format!(
                "{CONFIG}: >{path}< is a directory: only files can be listed (gitz add {path} lists every file below it)"
            ));
        }
    }
    Ok(Some(list))
}

fn quote(path: &str) -> String {
    let mut out = String::from("\"");
    for c in path.chars() {
        if matches!(c, '\\' | '"' | '$' | '`') {
            out.push('\\');
        }
        out.push(c);
    }
    out.push('"');
    out
}

// content of gitz.sh with the paths added at the end of the list
pub fn add(text: &str, paths: &[String]) -> Result<String, String> {
    let lines: Vec<&str> = text.lines().collect();
    let (open, close) = block(&lines)?;
    // the same indentation as the last element
    let indent = (open + 1..close)
        .rev()
        .find(|i| !lines[*i].trim().is_empty())
        .map(|i| lines[i][..lines[i].len() - lines[i].trim_start().len()].to_string())
        .unwrap_or_else(|| "    ".to_string());
    let mut out: Vec<String> = lines[..close].iter().map(|l| l.to_string()).collect();
    for path in paths {
        out.push(format!("{indent}{}", quote(path)));
    }
    out.extend(lines[close..].iter().map(|l| l.to_string()));
    Ok(out.join("\n") + "\n")
}

// content of gitz.sh without the lines of the paths
pub fn remove(text: &str, paths: &[String]) -> Result<String, String> {
    let lines: Vec<&str> = text.lines().collect();
    let (open, close) = block(&lines)?;
    let mut out = Vec::new();
    for (i, line) in lines.iter().enumerate() {
        if i > open && i < close {
            if let Some(path) = element(line).map_err(|e| format!("line {}: {e}", i + 1))? {
                if paths.contains(&path) {
                    continue;
                }
            }
        }
        out.push(line.to_string());
    }
    Ok(out.join("\n") + "\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    const TEXT: &str = "#!/bin/bash\n\n# GITZ_LIST in a comment\nGITZ_LIST=(\n    \".env\"\n    # comment between elements\n    \"config/with space.json\"   # after\n    'single $x'\n    bare/file.txt\n    \"a\\$b\\\"c\"\n)\n";

    #[test]
    fn parses() {
        assert_eq!(
            parse(TEXT).unwrap(),
            vec![".env", "config/with space.json", "single $x", "bare/file.txt", "a$b\"c"]
        );
        assert_eq!(parse("GITZ_LIST=(\n)\n").unwrap(), Vec::<String>::new());
    }

    #[test]
    fn refuses() {
        for (text, part) in [
            ("", "there is no line"),
            ("GITZ_LIST=(\n\".env\"\n", "not closed"),
            ("GITZ_LIST=(\n\"$HOME/x\"\n)\n", "not supported"),
            ("GITZ_LIST=(\n\"a\" \"b\"\n)\n", "one element in one line"),
            ("GITZ_LIST=( \"a\" )\n", "nothing can follow"),
            ("GITZ_LIST=(\n\"a\"\n\"a\"\n)\n", "listed twice"),
            ("GITZ_LIST=(\n\"/abs\"\n)\n", "relative"),
            ("GITZ_LIST=(\n\"../x\"\n)\n", "must not contain"),
            ("GITZ_LIST=(\n\"dir/\"\n)\n", "directory"),
            ("GITZ_LIST=(\n\"gitz.sh\"\n)\n", "itself"),
            ("GITZ_LIST=(\n\"a\"\n)\nGITZ_LIST+=(\"b\")\n", "only once"),
            ("GITZ_LIST=(\n$X\n)\n", "without quotes"),
        ] {
            let e = parse(text).unwrap_err();
            assert!(e.contains(part), ">{text}< gave >{e}<, expected >{part}<");
        }
    }

    #[test]
    fn env_pairs_and_mask() {
        // a file without them
        assert_eq!(parse_env(TEXT).unwrap(), EnvConfig { pairs: vec![], mask: "ENCODEMASK".to_string() });

        let text = format!("{TEXT}\n# GITZ_ENV=( in a comment\nGITZ_ENV=(\n    \".env::.env.enc\"   # after\n    # between\n    'conf/a b.env::conf/a b.env.enc'\n)\nGITZ_MASK=\"MY_MASK\" # after\n");
        let env = parse_env(&text).unwrap();
        assert_eq!(env.mask, "MY_MASK");
        assert_eq!(
            env.pairs,
            vec![
                EnvPair { plain: ".env".to_string(), encrypted: ".env.enc".to_string() },
                EnvPair { plain: "conf/a b.env".to_string(), encrypted: "conf/a b.env.enc".to_string() },
            ]
        );
        // GITZ_LIST is read as before, and add / remove touch only GITZ_LIST
        assert_eq!(parse(&text).unwrap().len(), 5);
        let added = add(&text, &["new".to_string()]).unwrap();
        assert_eq!(parse_env(&added).unwrap(), env);
        assert_eq!(parse_env(&remove(&added, &[".env".to_string()]).unwrap()).unwrap(), env);

        assert_eq!(parse_env("GITZ_LIST=(\n)\nGITZ_ENV=(\n)\nGITZ_MASK=M\n").unwrap(), EnvConfig { pairs: vec![], mask: "M".to_string() });
        // the name inside of a path of GITZ_LIST is not a second definition
        assert!(parse_env("GITZ_LIST=(\n\"docs/GITZ_ENV.md\"\nGITZ_ENV.md\n)\nGITZ_ENV=(\n)\n").is_ok());
    }

    #[test]
    fn env_refuses() {
        for (text, part) in [
            ("GITZ_ENV=(\n\".env\"\n)\n", "is not a pair"),
            ("GITZ_ENV=(\n\".env::\"\n)\n", "an empty path"),
            ("GITZ_ENV=(\n\"::.env.enc\"\n)\n", "an empty path"),
            ("GITZ_ENV=(\n\".env::.env\"\n)\n", "used twice"),
            ("GITZ_ENV=(\n\"a::b\"\n\"c::b\"\n)\n", "used twice"),
            ("GITZ_ENV=(\n\"a::b\"\n\"b::c\"\n)\n", "used twice"),
            ("GITZ_ENV=(\n\"../a::b\"\n)\n", "must not contain"),
            ("GITZ_ENV=(\n\"a::/abs\"\n)\n", "relative"),
            ("GITZ_ENV=(\n\"a::gitz.sh\"\n)\n", "itself"),
            ("GITZ_ENV=(\n\"$A::b\"\n)\n", "not supported"),
            ("GITZ_ENV=(\n\"a::b\"\n", "not closed"),
            ("GITZ_ENV=( \"a::b\" )\n", "nothing can follow"),
            ("GITZ_ENV=(\n)\nGITZ_ENV=(\n)\n", "the second GITZ_ENV=("),
            ("GITZ_ENV=(\n)\nGITZ_ENV+=(\"a::b\")\n", "only once"),
            ("GITZ_MASK=A\nGITZ_MASK=B\n", "only once"),
            ("GITZ_MASK=\"A B\"\n", "not the name of a variable"),
            ("GITZ_MASK=\"1A\"\n", "not the name of a variable"),
            ("GITZ_MASK=\n", "empty element"),
            ("GITZ_MASK=\"\"\n", "not the name of a variable"),
            ("GITZ_MASK=\"$X\"\n", "not supported"),
            ("GITZ_MASK=A B\n", "after the value"),
        ] {
            let e = parse_env(text).unwrap_err();
            assert!(e.contains(part), ">{text}< gave >{e}<, expected >{part}<");
        }
    }

    #[test]
    fn adds_and_removes() {
        let added = add(TEXT, &["new file".to_string(), "x$y".to_string()]).unwrap();
        assert!(added.contains("    \"a\\$b\\\"c\"\n    \"new file\"\n    \"x\\$y\"\n)\n"), "{added}");
        assert_eq!(parse(&added).unwrap().len(), 7);

        let removed = remove(&added, &["new file".to_string(), ".env".to_string()]).unwrap();
        assert_eq!(
            parse(&removed).unwrap(),
            vec!["config/with space.json", "single $x", "bare/file.txt", "a$b\"c", "x$y"]
        );
        assert!(removed.contains("# comment between elements"));

        assert_eq!(add("GITZ_LIST=(\n)\n", &["a".to_string()]).unwrap(), "GITZ_LIST=(\n    \"a\"\n)\n");
    }
}
