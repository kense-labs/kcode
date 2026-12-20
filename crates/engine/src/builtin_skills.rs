//! Built-in Kburn skills bundled directly into `kcode-engine` (`crates/engine/builtin-skills/`).
//!
//! Materializes the embedded skill files into `<data_dir>/builtin/skills/<skill-name>/`
//! (ending with `/skills/<name>/SKILL.md` so both KCode UI chip matching and every agent
//! harness can read the real `SKILL.md` and run companion scripts like `k-init/scripts/init-kstudio.py`).

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};

use kcode_proto::invocation::Skill;

include!(concat!(env!("OUT_DIR"), "/builtin_skills_bundle.rs"));

pub const DIGEST: &str = EMBEDDED_BUILTIN_SKILLS_DIGEST;

const DIGEST_FILE: &str = ".digest";
static MATERIALIZE_LOCK: Mutex<()> = Mutex::new(());
static STAGING_SEQ: AtomicU64 = AtomicU64::new(1);

pub fn skills_root(data_dir: &Path) -> PathBuf {
    data_dir.join("builtin").join("skills")
}

/// Ensures the embedded built-in skills are extracted and up-to-date under
/// `<data_dir>/builtin/skills/`. Fast-paths when `.digest` matches.
pub fn ensure_materialized(data_dir: &Path) -> std::io::Result<PathBuf> {
    let root = skills_root(data_dir);
    if is_current(&root) {
        return Ok(root);
    }

    let _guard = MATERIALIZE_LOCK
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    if is_current(&root) {
        return Ok(root);
    }

    let parent = root
        .parent()
        .expect("builtin skills root always has a parent directory");
    std::fs::create_dir_all(parent)?;

    let seq = STAGING_SEQ.fetch_add(1, Ordering::Relaxed);
    let staging = parent.join(format!(".skills-staging-{}-{seq}", std::process::id()));
    if staging.exists() {
        let _ = std::fs::remove_dir_all(&staging);
    }
    std::fs::create_dir_all(&staging)?;

    let write_result = (|| -> std::io::Result<()> {
        for &(rel_path, executable, bytes) in EMBEDDED_BUILTIN_SKILLS_FILES {
            let dest = staging.join(rel_path);
            if let Some(dir) = dest.parent() {
                std::fs::create_dir_all(dir)?;
            }
            std::fs::write(&dest, bytes)?;
            #[cfg(unix)]
            if executable {
                use std::os::unix::fs::PermissionsExt;
                let mut perms = std::fs::metadata(&dest)?.permissions();
                perms.set_mode(0o755);
                std::fs::set_permissions(&dest, perms)?;
            }
            #[cfg(not(unix))]
            let _ = executable;
        }
        std::fs::write(staging.join(DIGEST_FILE), DIGEST)?;
        Ok(())
    })();

    if let Err(err) = write_result {
        let _ = std::fs::remove_dir_all(&staging);
        return Err(err);
    }

    let backup = parent.join(format!(".skills-old-{}-{seq}", std::process::id()));
    let had_old = root.exists();
    if had_old {
        if let Err(err) = std::fs::rename(&root, &backup) {
            // Fall back to direct removal if moving the old directory fails.
            tracing::warn!(path = %root.display(), %err, "failed to move stale built-in skills; removing in place");
            std::fs::remove_dir_all(&root)?;
        }
    }
    if let Err(err) = std::fs::rename(&staging, &root) {
        let _ = std::fs::remove_dir_all(&staging);
        if had_old && backup.exists() {
            let _ = std::fs::rename(&backup, &root);
        }
        return Err(err);
    }
    if backup.exists() {
        let _ = std::fs::remove_dir_all(&backup);
    }
    Ok(root)
}

fn is_current(root: &Path) -> bool {
    if EMBEDDED_BUILTIN_SKILLS_FILES.is_empty() {
        return false;
    }
    let Ok(stamp) = std::fs::read_to_string(root.join(DIGEST_FILE)) else {
        return false;
    };
    stamp.trim() == DIGEST && root.join("k-init").join("SKILL.md").is_file()
}

/// Discovers only the top-level built-in skills (`<root>/<name>/SKILL.md`), sorted by name.
/// Deliberately avoids recursing into nested template trees such as `k-init/assets/factory/kstudio-skills/`.
pub fn discover(data_dir: &Path) -> Vec<Skill> {
    let root = match ensure_materialized(data_dir) {
        Ok(root) => root,
        Err(error) => {
            tracing::warn!(%error, "failed to materialize built-in skills");
            return Vec::new();
        }
    };
    let entries = match std::fs::read_dir(&root) {
        Ok(entries) => entries,
        Err(error) => {
            tracing::warn!(path = %root.display(), %error, "failed to read built-in skills directory");
            return Vec::new();
        }
    };
    let mut dirs: Vec<PathBuf> = entries
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|path| path.is_dir())
        .collect();
    dirs.sort();

    let mut skills = Vec::with_capacity(dirs.len());
    for dir in dirs {
        let skill_md = dir.join("SKILL.md");
        if !skill_md.is_file() {
            continue;
        }
        match kcode_harness::skills::read_skill(&skill_md) {
            Ok(Some(skill)) => skills.push(skill),
            Ok(None) => {}
            Err(error) => {
                tracing::warn!(path = %skill_md.display(), %error, "skipping unreadable built-in skill");
            }
        }
    }
    skills
}

/// Appends built-in skills to `skills` without overriding any user- or project-provided skill
/// that shares the same name (and preserving existing ordering).
pub fn merge_into(skills: &mut Vec<Skill>, data_dir: &Path) {
    let existing: HashSet<String> = skills.iter().map(|s| s.name.clone()).collect();
    for skill in discover(data_dir) {
        if !existing.contains(&skill.name) {
            skills.push(skill);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const EXPECTED_KBURN_SKILLS: &[&str] = &[
        "k-clean",
        "k-go",
        "k-goal",
        "k-init",
        "k-loop",
        "k-plan",
        "k-progress",
        "k-review",
        "k-status",
        "k-task",
        "k-wiki",
        "k-yolo",
        "klang",
    ];

    #[test]
    fn materializes_and_discovers_all_12_kburn_skills() {
        let tmp = tempfile::tempdir().unwrap();
        let skills = discover(tmp.path());
        let names: Vec<&str> = skills.iter().map(|s| s.name.as_str()).collect();
        assert_eq!(names, EXPECTED_KBURN_SKILLS);

        for skill in &skills {
            assert!(skill.enabled, "built-in skill {} must be enabled", skill.name);
            assert!(
                !skill.description.trim().is_empty(),
                "built-in skill {} must have a description",
                skill.name
            );
            let normalized = skill.path.replace('\\', "/");
            assert!(
                normalized.ends_with(&format!("/builtin/skills/{}/SKILL.md", skill.name)),
                "unexpected path for {}: {}",
                skill.name,
                skill.path
            );
            assert!(Path::new(&skill.path).is_file());
        }

        // k-init must ship with its executable bootstrap script and complete factory assets.
        let init_script = skills_root(tmp.path())
            .join("k-init")
            .join("scripts")
            .join("init-kstudio.py");
        assert!(init_script.is_file());
        assert!(
            skills_root(tmp.path())
                .join("k-init/assets/factory/kstudio-project-skeleton/.gitignore")
                .is_file()
        );
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(&init_script).unwrap().permissions().mode();
            assert_ne!(mode & 0o111, 0, "init-kstudio.py must be executable");
        }
    }

    #[test]
    fn merge_preserves_user_overrides_and_ordering() {
        let tmp = tempfile::tempdir().unwrap();
        let mut skills = vec![
            Skill {
                name: "custom-first".into(),
                path: "/repo/.agents/skills/custom-first/SKILL.md".into(),
                description: "custom".into(),
                enabled: true,
                command: None,
            },
            Skill {
                name: "k-status".into(),
                path: "/repo/.agents/skills/k-status/SKILL.md".into(),
                description: "project override".into(),
                enabled: true,
                command: None,
            },
        ];
        merge_into(&mut skills, tmp.path());
        assert_eq!(skills[0].name, "custom-first");
        let k_status: Vec<_> = skills.iter().filter(|s| s.name == "k-status").collect();
        assert_eq!(k_status.len(), 1);
        assert_eq!(k_status[0].description, "project override");
        assert_eq!(skills.len(), 1 + EXPECTED_KBURN_SKILLS.len());
    }

    #[test]
    fn stale_digest_triggers_clean_rematerialization() {
        let tmp = tempfile::tempdir().unwrap();
        let root = ensure_materialized(tmp.path()).unwrap();
        let sentinel = root.join("stale.txt");
        std::fs::write(&sentinel, "old").unwrap();
        std::fs::write(root.join(DIGEST_FILE), "stale-digest").unwrap();

        let refreshed = ensure_materialized(tmp.path()).unwrap();
        assert_eq!(refreshed, root);
        assert!(!sentinel.exists(), "stale files should be replaced");
        assert_eq!(
            std::fs::read_to_string(root.join(DIGEST_FILE)).unwrap().trim(),
            DIGEST
        );
    }
}
