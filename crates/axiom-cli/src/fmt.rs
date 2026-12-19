//! Axiom formatter; filesystem operations are anchored to verified directory handles.
//!
//! Publication contract: a changed file is written to an exclusive temporary
//! file in the same directory and renamed over the original. While it does
//! that, `fmt` holds an exclusive advisory lock (`flock`) on the directory, so
//! two `fmt` runs, or any tool that takes the same lock, never overlap. Right
//! before the rename the original is opened again and must still be the same
//! file with the same bytes; otherwise the file is reported and left alone.
//! A writer that ignores the lock and changes the file between that last
//! comparison and the rename loses its change, as with any save by rename.
//! POSIX has no compare-and-swap for a directory entry, so this window is part
//! of the contract.
//!
//! Descriptor use: a directory is formatted while it is walked. Only the
//! directory handles on the current path and one file are open at a time, so
//! the number of open descriptors follows the depth limit, not the file count.
use axiom_core::format::{format_source, FormatError};

#[cfg(unix)]
mod unix {
    use super::{format_source, FormatError};
    use axiom_core::{
        settings,
        surface::{self, Surface},
    };
    use std::{
        ffi::{CStr, CString, OsStr, OsString},
        fs::File,
        io::{self, Read, Seek, SeekFrom, Write},
        os::{
            fd::{AsRawFd, FromRawFd, IntoRawFd},
            unix::{
                ffi::{OsStrExt, OsStringExt},
                fs::MetadataExt,
            },
        },
        path::{Component, Path, PathBuf},
    };

    const MAX_ENTRIES: usize = 10_000;
    const MAX_FILE: u64 = 2 * 1024 * 1024;
    pub(crate) const EXCLUDED: &[&str] = &[
        ".git",
        "node_modules",
        "out",
        "dist",
        ".vscode-test",
        "target",
    ];

    fn cstr(name: &OsStr) -> io::Result<CString> {
        CString::new(name.as_bytes())
            .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "NUL in path"))
    }
    // `mode` is an unsigned int because `openat` takes it as a variadic argument;
    // `mode_t` is narrower than that on some platforms (macOS).
    pub(crate) fn open_at(
        dir: &File,
        name: &OsStr,
        flags: i32,
        mode: libc::c_uint,
    ) -> io::Result<File> {
        let name = cstr(name)?;
        // SAFETY: dir stays open; name is a terminated string; successful fd is owned once.
        let fd = unsafe {
            libc::openat(
                dir.as_raw_fd(),
                name.as_ptr(),
                flags | libc::O_CLOEXEC | libc::O_NOFOLLOW,
                mode,
            )
        };
        if fd < 0 {
            Err(io::Error::last_os_error())
        } else {
            Ok(unsafe { File::from_raw_fd(fd) })
        }
    }
    fn parent_and_name(path: &Path) -> io::Result<(File, OsString)> {
        let components = path.components();
        let mut dir = if path.is_absolute() {
            File::open("/")?
        } else {
            File::open(".")?
        };
        let mut parts = Vec::new();
        for part in components {
            match part {
                Component::RootDir | Component::CurDir => {}
                Component::Normal(name) => parts.push(name.to_os_string()),
                _ => {
                    return Err(io::Error::new(
                        io::ErrorKind::InvalidInput,
                        "parent and prefix components are not supported",
                    ))
                }
            }
        }
        let name = parts.pop().ok_or_else(|| {
            io::Error::new(io::ErrorKind::InvalidInput, "path has no final component")
        })?;
        for part in parts {
            dir = open_at(&dir, &part, libc::O_RDONLY | libc::O_DIRECTORY, 0)?;
        }
        Ok((dir, name))
    }
    pub(crate) fn open_source(dir: &File, name: &OsStr) -> io::Result<File> {
        open_at(dir, name, libc::O_RDONLY | libc::O_NONBLOCK, 0)
    }
    pub(crate) fn text(file: &File) -> io::Result<String> {
        let metadata = file.metadata()?;
        if !metadata.is_file() || metadata.len() > MAX_FILE {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "source is not a regular file or exceeds 2 MiB",
            ));
        }
        let mut f = file.try_clone()?;
        f.seek(SeekFrom::Start(0))?;
        let mut bytes = Vec::new();
        f.take(MAX_FILE + 1).read_to_end(&mut bytes)?;
        if bytes.len() as u64 > MAX_FILE {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "file exceeds 2 MiB",
            ));
        }
        String::from_utf8(bytes)
            .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "source is not UTF-8"))
    }
    pub(crate) fn formattable(path: &Path) -> bool {
        matches!(
            path.extension()
                .and_then(|x| x.to_str())
                .map(str::to_ascii_lowercase)
                .as_deref(),
            Some("axiom" | "ax" | "nao")
        )
    }
    fn clear_errno() {
        // SAFETY: the errno location is valid for the calling thread.
        #[cfg(any(target_os = "linux", target_os = "android"))]
        unsafe {
            *libc::__errno_location() = 0;
        }
        #[cfg(any(target_os = "macos", target_os = "ios", target_os = "freebsd"))]
        unsafe {
            *libc::__error() = 0;
        }
    }
    /// Names in an opened directory, read through the handle and not through a
    /// path, so a renamed or replaced directory cannot redirect the listing.
    fn entry_names(dir: &File, count: &mut usize) -> io::Result<Vec<OsString>> {
        // A second description: the stream moves its own position and closes it.
        let listing = open_at(dir, OsStr::new("."), libc::O_RDONLY | libc::O_DIRECTORY, 0)?;
        let fd = listing.into_raw_fd();
        // SAFETY: fd is an owned directory descriptor; the stream takes it over.
        let stream = unsafe { libc::fdopendir(fd) };
        if stream.is_null() {
            let error = io::Error::last_os_error();
            // SAFETY: the stream was not created, so fd is still ours to close.
            unsafe {
                libc::close(fd);
            }
            return Err(error);
        }
        let mut names = Vec::new();
        let result = loop {
            clear_errno();
            // SAFETY: stream is open; the entry is read before the next call.
            let entry = unsafe { libc::readdir(stream) };
            if entry.is_null() {
                let error = io::Error::last_os_error();
                break match error.raw_os_error() {
                    Some(0) | None => Ok(()),
                    Some(_) => Err(error),
                };
            }
            // SAFETY: d_name is a terminated string inside the entry.
            let name = unsafe { CStr::from_ptr((*entry).d_name.as_ptr()) }.to_bytes();
            if name == b"." || name == b".." {
                continue;
            }
            *count += 1;
            if *count > MAX_ENTRIES {
                break Err(io::Error::new(
                    io::ErrorKind::InvalidData,
                    "workspace exceeds entry limit",
                ));
            }
            names.push(OsString::from_vec(name.to_vec()));
        };
        // SAFETY: stream is open and not used afterwards; this also closes fd.
        unsafe {
            libc::closedir(stream);
        }
        result.map(|()| names)
    }
    /// Called for every formattable file: its directory, its name in that
    /// directory, the opened file and the path to print.
    pub(crate) type Visit<'a> = dyn FnMut(&File, &OsStr, File, &Path) + 'a;

    /// Visits every formattable file below `dir` in sorted order. Nothing is
    /// collected: only the directory handles on the current path stay open.
    pub(crate) fn walk(
        dir: &File,
        path: &Path,
        depth: usize,
        count: &mut usize,
        visit: &mut Visit<'_>,
    ) -> io::Result<()> {
        walk_kept(dir, path, depth, count, &formattable, visit)
    }

    /// The same walk for the regular files whose path `keep` takes.
    pub(crate) fn walk_kept(
        dir: &File,
        path: &Path,
        depth: usize,
        count: &mut usize,
        keep: &dyn Fn(&Path) -> bool,
        visit: &mut Visit<'_>,
    ) -> io::Result<()> {
        if depth > 64 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "directory depth exceeds 64",
            ));
        }
        let mut names = entry_names(dir, count)?;
        names.sort();
        for name in names {
            if EXCLUDED.iter().any(|x| name == OsStr::new(x)) {
                continue;
            }
            let child = match open_source(dir, &name) {
                Ok(child) => child,
                Err(e) if e.raw_os_error() == Some(libc::ELOOP) => continue,
                Err(e) => return Err(e),
            };
            let meta = child.metadata()?;
            let target = path.join(&name);
            if meta.is_dir() {
                walk_kept(&child, &target, depth + 1, count, keep, visit)?;
            } else if meta.is_file() && keep(&target) {
                visit(dir, &name, child, &target);
            }
        }
        Ok(())
    }
    /// Exclusive advisory lock on a directory, held while one file is published.
    struct DirLock<'a>(&'a File);
    impl<'a> DirLock<'a> {
        fn acquire(dir: &'a File) -> io::Result<Self> {
            loop {
                // SAFETY: dir is an open descriptor for the whole call.
                if unsafe { libc::flock(dir.as_raw_fd(), libc::LOCK_EX) } == 0 {
                    return Ok(Self(dir));
                }
                let error = io::Error::last_os_error();
                if error.kind() != io::ErrorKind::Interrupted {
                    return Err(io::Error::new(
                        error.kind(),
                        format!("cannot lock the directory: {error}"),
                    ));
                }
            }
        }
    }
    impl Drop for DirLock<'_> {
        fn drop(&mut self) {
            // SAFETY: the descriptor is still open; a failed unlock ends with the handle.
            unsafe {
                libc::flock(self.0.as_raw_fd(), libc::LOCK_UN);
            }
        }
    }
    fn create_temp(dir: &File) -> io::Result<(OsString, File)> {
        let mut random = File::open("/dev/urandom")?;
        for _ in 0..16 {
            let mut bytes = [0u8; 16];
            random.read_exact(&mut bytes)?;
            let name = OsString::from(format!(
                ".axiom-fmt-{}",
                bytes.iter().map(|b| format!("{b:02x}")).collect::<String>()
            ));
            match open_at(
                dir,
                &name,
                libc::O_WRONLY | libc::O_CREAT | libc::O_EXCL,
                0o600,
            ) {
                Ok(f) => return Ok((name, f)),
                Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(e) => return Err(e),
            }
        }
        Err(io::Error::new(
            io::ErrorKind::AlreadyExists,
            "could not create unique temporary file",
        ))
    }
    fn unlink(dir: &File, name: &OsStr) {
        if let Ok(name) = cstr(name) {
            unsafe {
                libc::unlinkat(dir.as_raw_fd(), name.as_ptr(), 0);
            }
        }
    }
    pub(crate) fn write_atomically(
        dir: &File,
        name: &OsStr,
        original: &File,
        before: &str,
        output: &str,
    ) -> io::Result<()> {
        let _lock = DirLock::acquire(dir)?;
        let original_metadata = original.metadata()?;
        let (temporary, mut file) = create_temp(dir)?;
        let result = (|| {
            file.write_all(output.as_bytes())?;
            // SAFETY: file is an owned descriptor and mode comes from the original file.
            if unsafe { libc::fchmod(file.as_raw_fd(), original_metadata.mode() as libc::mode_t) }
                != 0
            {
                return Err(io::Error::last_os_error());
            }
            file.sync_all()?;
            let current = open_source(dir, name)?;
            let now = current.metadata()?;
            if !now.is_file()
                || now.dev() != original_metadata.dev()
                || now.ino() != original_metadata.ino()
                || text(&current)? != before
            {
                return Err(io::Error::other("source changed during formatting"));
            }
            // The directory lock excludes every cooperating writer. One that ignores it
            // can still change the entry between this check and the rename; see the
            // publication contract at the top of this file.
            let from = cstr(&temporary)?;
            let to = cstr(name)?;
            // SAFETY: both names are relative to the same still-open directory.
            if unsafe {
                libc::renameat(dir.as_raw_fd(), from.as_ptr(), dir.as_raw_fd(), to.as_ptr())
            } != 0
            {
                return Err(io::Error::last_os_error());
            }
            Ok(())
        })();
        if result.is_err() {
            unlink(dir, &temporary);
        }
        result
    }
    /// `Ok(None)` = skipped draft, `Ok(Some(changed))` otherwise.
    fn format_entry(
        parent: &File,
        name: &OsStr,
        source: &File,
        check: bool,
        from: Surface,
        to: Surface,
    ) -> io::Result<Option<bool>> {
        let before = text(source)?;
        let after = if from == Surface::Braces && to == Surface::Braces {
            match format_source(&before) {
                Ok(after) => after,
                Err(FormatError::Draft) => return Ok(None),
                Err(e) => return Err(io::Error::new(io::ErrorKind::InvalidData, e.to_string())),
            }
        } else {
            match surface::parse(from, &before) {
                Ok(parsed) => {
                    let output = surface::print(to, &parsed.tree);
                    if surface::parse(to, &output).map(|again| again.tree).ok() != Some(parsed.tree)
                    {
                        return Err(io::Error::new(
                            io::ErrorKind::InvalidData,
                            "this surface conversion does not round-trip; file left unchanged",
                        ));
                    }
                    output
                }
                Err(error) if error.code == "draft" => return Ok(None),
                Err(error) => {
                    return Err(io::Error::new(
                        io::ErrorKind::InvalidData,
                        error.to_string(),
                    ))
                }
            }
        };
        if before == after {
            return Ok(Some(false));
        }
        if !check {
            write_atomically(parent, name, source, &before, &after)?;
        }
        Ok(Some(true))
    }
    pub(crate) fn open_target(path: &Path) -> io::Result<(File, OsString, File)> {
        let (parent, name) = parent_and_name(path)?;
        let source = open_source(&parent, &name)?;
        Ok((parent, name, source))
    }
    pub fn run(args: &[String]) -> u8 {
        use crate::{
            argument,
            commands::{file_plan, FileMode},
        };
        let plan = file_plan(args.to_vec(), FileMode::FormatMode);
        let Some(target_path) = argument(args, plan.file) else {
            return usage();
        };
        let check = plan.check;
        let from = argument(args, plan.from_form).and_then(Surface::from_name);
        let to = argument(args, plan.to_form).and_then(Surface::from_name);
        let path = PathBuf::from(target_path);
        let target = if path == Path::new(".") {
            File::open(".").map(|f| (None, None, f))
        } else {
            open_target(&path).map(|(p, n, f)| (Some(p), Some(n), f))
        };
        let (parent, name, target) = match target {
            Ok(x) => x,
            Err(e) => {
                eprintln!("{}: {e}", path.display());
                return 2;
            }
        };
        let metadata = match target.metadata() {
            Ok(x) => x,
            Err(e) => {
                eprintln!("{}: {e}", path.display());
                return 2;
            }
        };
        let (mut changed, mut failed) = (0, 0);
        let root = if metadata.is_dir() {
            path.clone()
        } else {
            crate::folder::root_for_source(&path)
        };
        let configured = crate::folder::settings(&root)
            .and_then(|s| s.stored)
            .and_then(|s| Surface::from_name(&s))
            .unwrap_or(Surface::Braces);
        let identity = |m: &std::fs::Metadata| (m.dev(), m.ino());
        let root_id = if metadata.is_dir() {
            Some(identity(&metadata))
        } else {
            std::fs::metadata(&root).ok().as_ref().map(identity)
        };
        let mut visit = |parent: &File, name: &OsStr, source: File, display: &Path| {
            let config = name.to_str().is_some_and(settings::is_settings)
                && root_id.is_some()
                && parent.metadata().ok().as_ref().map(identity) == root_id;
            let (from, to) = if config {
                (Surface::Braces, Surface::Braces)
            } else {
                (from.unwrap_or(configured), to.unwrap_or(configured))
            };
            match format_entry(parent, name, &source, check, from, to) {
                Ok(Some(true)) => {
                    changed += 1;
                    println!("{}", display.display());
                }
                Ok(_) => {}
                Err(e) => {
                    failed += 1;
                    eprintln!("{}: {e}", display.display());
                }
            }
        };
        if metadata.is_dir() {
            // The first pass only applies the limits, so a tree that is too large
            // or too deep is refused before any file is touched.
            let walked = walk(&target, &path, 0, &mut 0, &mut |_, _, _, _| {})
                .and_then(|()| walk(&target, &path, 0, &mut 0, &mut visit));
            if let Err(e) = walked {
                eprintln!("{}: {e}", path.display());
                return 2;
            }
        } else if metadata.is_file() && formattable(&path) {
            visit(
                &parent.expect("a file target has a parent"),
                &name.expect("a file target has a name"),
                target,
                &path,
            );
        } else {
            eprintln!(
                "{}: expected a directory or .axiom/.ax/.nao file",
                path.display()
            );
            return 2;
        }
        if failed > 0 {
            2
        } else if check && changed > 0 {
            1
        } else {
            0
        }
    }
    fn usage() -> u8 {
        eprintln!("Usage: axiom fmt <directory|file.axiom|file.ax> [--check] [--from braces|indent|lines] [--as braces|indent|lines]");
        2
    }
    #[cfg(test)]
    mod tests {
        use super::*;
        use std::{
            fs,
            os::unix::fs::symlink,
            sync::atomic::{AtomicUsize, Ordering},
        };
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        struct Temp(PathBuf);
        impl Temp {
            fn new() -> Self {
                // The system directory may sit behind a symlink (macOS: /var).
                let base = fs::canonicalize(std::env::temp_dir()).unwrap();
                let p = base.join(format!(
                    "axiom-fmt-test-{}-{}",
                    std::process::id(),
                    NEXT.fetch_add(1, Ordering::Relaxed)
                ));
                fs::create_dir(&p).unwrap();
                Self(p)
            }
        }
        impl Drop for Temp {
            fn drop(&mut self) {
                let _ = fs::remove_dir_all(&self.0);
            }
        }

        #[test]
        fn refuses_symlinks_in_parent_and_file_components() {
            let root = Temp::new();
            let real = root.0.join("real");
            fs::create_dir(&real).unwrap();
            fs::write(real.join("a.axiom"), "project A {}\n").unwrap();
            symlink(&real, root.0.join("linked")).unwrap();
            symlink(real.join("a.axiom"), root.0.join("leaf.axiom")).unwrap();
            assert!(open_target(&root.0.join("linked/a.axiom")).is_err());
            assert!(open_target(&root.0.join("leaf.axiom")).is_err());
            assert_eq!(
                fs::read_to_string(real.join("a.axiom")).unwrap(),
                "project A {}\n"
            );
        }
        #[test]
        fn exclusive_temporary_creation_cannot_truncate_a_symlink_target() {
            let root = Temp::new();
            fs::write(root.0.join("victim"), "keep").unwrap();
            symlink(root.0.join("victim"), root.0.join("occupied")).unwrap();
            let dir = File::open(&root.0).unwrap();
            let result = open_at(
                &dir,
                OsStr::new("occupied"),
                libc::O_WRONLY | libc::O_CREAT | libc::O_EXCL,
                0o600,
            );
            assert!(result.is_err());
            assert_eq!(fs::read_to_string(root.0.join("victim")).unwrap(), "keep");
            let (first, f) = create_temp(&dir).unwrap();
            let (second, g) = create_temp(&dir).unwrap();
            assert_ne!(first, second);
            drop((f, g));
            unlink(&dir, &first);
            unlink(&dir, &second);
        }
        #[test]
        fn refuses_replaced_or_modified_source_before_rename() {
            let root = Temp::new();
            let path = root.0.join("a.axiom");
            fs::write(&path, "old").unwrap();
            let (dir, name, original) = open_target(&path).unwrap();
            fs::write(root.0.join("new"), "new").unwrap();
            fs::rename(root.0.join("new"), &path).unwrap();
            assert!(write_atomically(&dir, &name, &original, "old", "formatted").is_err());
            assert_eq!(fs::read_to_string(&path).unwrap(), "new");
        }
        #[test]
        fn refuses_symlink_or_in_place_edit_between_read_and_commit() {
            let root = Temp::new();
            let path = root.0.join("a.axiom");
            let victim = root.0.join("victim");
            fs::write(&path, "old").unwrap();
            fs::write(&victim, "keep").unwrap();
            let (dir, name, original) = open_target(&path).unwrap();
            fs::write(&path, "changed").unwrap();
            assert!(write_atomically(&dir, &name, &original, "old", "formatted").is_err());
            assert_eq!(fs::read_to_string(&path).unwrap(), "changed");
            fs::remove_file(&path).unwrap();
            symlink(&victim, &path).unwrap();
            assert!(write_atomically(&dir, &name, &original, "old", "formatted").is_err());
            assert_eq!(fs::read_to_string(&victim).unwrap(), "keep");
        }
        #[test]
        fn walk_stays_anchored_to_the_opened_directory_and_file() {
            let root = Temp::new();
            let original = root.0.join("original");
            let moved = root.0.join("moved");
            fs::create_dir(&original).unwrap();
            fs::write(original.join("a.axiom"), "original").unwrap();
            let dir = File::open(&root.0).unwrap();
            let mut visited = 0;
            walk(&dir, &root.0, 0, &mut 0, &mut |parent, name, source, _| {
                visited += 1;
                // The directory is swapped for another one after the file was opened.
                fs::rename(&original, &moved).unwrap();
                fs::create_dir(&original).unwrap();
                fs::write(original.join("a.axiom"), "replacement").unwrap();
                assert_eq!(text(&source).unwrap(), "original");
                write_atomically(parent, name, &source, "original", "formatted").unwrap();
            })
            .unwrap();
            assert_eq!(visited, 1);
            assert_eq!(
                fs::read_to_string(moved.join("a.axiom")).unwrap(),
                "formatted"
            );
            assert_eq!(
                fs::read_to_string(original.join("a.axiom")).unwrap(),
                "replacement"
            );
        }
        fn open_descriptors() -> usize {
            #[cfg(target_os = "linux")]
            let table = "/proc/self/fd";
            #[cfg(not(target_os = "linux"))]
            let table = "/dev/fd";
            fs::read_dir(table).unwrap().count()
        }
        #[test]
        fn walk_keeps_descriptor_use_independent_of_the_file_count() {
            let root = Temp::new();
            for d in 0..8 {
                let dir = root.0.join(format!("d{d}"));
                fs::create_dir(&dir).unwrap();
                for f in 0..40 {
                    fs::write(dir.join(format!("f{f}.axiom")), "project A {}\n").unwrap();
                }
            }
            let dir = File::open(&root.0).unwrap();
            let before = open_descriptors();
            let (mut visited, mut most) = (0, 0);
            walk(&dir, &root.0, 0, &mut 0, &mut |_, _, _, _| {
                visited += 1;
                most = most.max(open_descriptors());
            })
            .unwrap();
            assert_eq!(visited, 320);
            // Other tests run in the same process, so leave room for their handles;
            // one handle per file would be 320 above the start.
            assert!(most < before + 100, "{most} open, started with {before}");
        }
        #[test]
        fn publication_waits_for_the_directory_lock() {
            use std::{sync::mpsc, thread, time::Duration};
            let root = Temp::new();
            let path = root.0.join("a.axiom");
            fs::write(&path, "old").unwrap();
            let holder = File::open(&root.0).unwrap();
            let held = DirLock::acquire(&holder).unwrap();
            let (done, finished) = mpsc::channel();
            let target = path.clone();
            let worker = thread::spawn(move || {
                let (dir, name, original) = open_target(&target).unwrap();
                let result = write_atomically(&dir, &name, &original, "old", "formatted");
                done.send(()).unwrap();
                result
            });
            assert!(finished.recv_timeout(Duration::from_millis(300)).is_err());
            assert_eq!(fs::read_to_string(&path).unwrap(), "old");
            drop(held);
            finished.recv_timeout(Duration::from_secs(10)).unwrap();
            worker.join().unwrap().unwrap();
            assert_eq!(fs::read_to_string(&path).unwrap(), "formatted");
        }
        #[test]
        fn format_check_then_write_is_idempotent() {
            let root = Temp::new();
            let path = root.0.join("a.axiom");
            fs::write(&path, "project A {\ncomponent B {}\n}\n").unwrap();
            let arg = path.to_str().unwrap().to_owned();
            assert_eq!(run(&[arg.clone(), "--check".into()]), 1);
            assert_eq!(run(std::slice::from_ref(&arg)), 0);
            assert_eq!(
                fs::read_to_string(&path).unwrap(),
                "project A {\n    component B {}\n}\n"
            );
            assert_eq!(run(&[arg, "--check".into()]), 0);
        }
    }
}

#[cfg(unix)]
pub use unix::run;
#[cfg(unix)]
pub(crate) use unix::{
    formattable, open_at, open_source, open_target, text, walk, walk_kept, write_atomically,
    EXCLUDED,
};
#[cfg(not(unix))]
pub fn run(_args: &[String]) -> u8 {
    eprintln!("axiom fmt is not yet supported on this platform");
    2
}
