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
 */
use std::collections::HashSet;
use std::fs;
use std::path::{Component, Path};

pub const CONFIG: &str = "gitz.sh";
const OPEN: &str = "GITZ_LIST=(";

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
    let mut open = None;
    for (i, line) in lines.iter().enumerate() {
        let trimmed = line.trim();
        if trimmed.starts_with('#') {
            continue;
        }
        if trimmed.starts_with(OPEN) {
            if open.is_some() {
                return Err(format!("line {}: the second {OPEN}, there can be only one list", i + 1));
            }
            let rest = trimmed[OPEN.len()..].trim();
            if !rest.is_empty() && !rest.starts_with('#') {
                return Err(format!(
                    "line {}: nothing can follow {OPEN} in the same line (found >{rest}<): one element in each of the next lines, then a line with )",
                    i + 1
                ));
            }
            open = Some(i);
        } else if trimmed.contains("GITZ_LIST") && open.is_none_or(|o| block_end(lines, o).is_some_and(|e| i > e)) {
            return Err(format!(
                "line {}: GITZ_LIST can be defined only once, as {OPEN} ... ): gitz reads this file, it doesn't execute it",
                i + 1
            ));
        }
    }
    let open = open.ok_or_else(|| format!("there is no line >{OPEN}<"))?;
    let close = block_end(lines, open).ok_or_else(|| format!("the list which starts in line {} is not closed with a line )", open + 1))?;
    Ok((open, close))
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
