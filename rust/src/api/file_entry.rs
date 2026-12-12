use std::{
    fs,
    io::{self, Read, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    time::{Duration, Instant, UNIX_EPOCH},
};

#[derive(Debug, Clone)]
pub struct TransferByteProgress {
    pub percent: u8,
    pub copied_bytes: u64,
    pub total_bytes: u64,
}

#[derive(Debug, Clone)]
pub struct FileEntry {
    pub name: std::string::String,
    pub path: std::string::String,
    pub is_directory: bool,
    pub is_file: bool,
    pub size_bytes: u64,
    pub modified_seconds: i64,
}

pub(crate) fn entry_from_metadata(
    name: std::string::String,
    path: std::string::String,
    metadata: &fs::Metadata,
) -> FileEntry {
    let modified_seconds = metadata
        .modified()
        .ok()
        .and_then(|time| time.duration_since(UNIX_EPOCH).ok())
        .map(|duration| duration.as_secs() as i64)
        .unwrap_or(0);

    FileEntry {
        name,
        path,
        is_directory: metadata.is_dir(),
        is_file: metadata.is_file(),
        size_bytes: metadata.len(),
        modified_seconds,
    }
}

#[derive(Debug)]
pub enum FileOperationError {
    Io(std::string::String),
    InvalidName(std::string::String),
    DestinationExists(std::string::String),
    UnsupportedSymlink(std::string::String),
    InvalidPath(std::string::String),
}

impl From<io::Error> for FileOperationError {
    fn from(error: io::Error) -> Self {
        Self::Io(error.to_string())
    }
}

fn path_exists_no_follow(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok()
}

fn is_cross_device_error(error: &io::Error) -> bool {
    #[cfg(unix)]
    {
        return error.raw_os_error() == Some(18);
    }
    #[cfg(windows)]
    {
        return error.raw_os_error() == Some(17);
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = error;
        false
    }
}

pub(crate) fn move_path_with_fallback(source: &Path, destination: &Path) -> io::Result<()> {
    match fs::rename(source, destination) {
        Ok(()) => Ok(()),
        Err(error) if is_cross_device_error(&error) => {
            copy_for_move_recursive(source, destination).inspect_err(|_| {
                let _ = remove_existing(destination);
            })?;
            remove_existing(source).map_err(|e| match e {
                FileOperationError::Io(msg) => io::Error::other(msg),
                other => io::Error::other(format!("{other:?}")),
            })
        }
        Err(error) => Err(error),
    }
}

fn copy_for_move_recursive(source: &Path, destination: &Path) -> io::Result<()> {
    let metadata = fs::symlink_metadata(source)?;
    if metadata.file_type().is_symlink() {
        #[cfg(unix)]
        {
            let target = fs::read_link(source)?;
            return std::os::unix::fs::symlink(target, destination);
        }
        #[cfg(not(unix))]
        {
            return Err(io::Error::new(
                io::ErrorKind::Unsupported,
                "Cannot move symlink across devices",
            ));
        }
    }
    if metadata.is_dir() {
        fs::create_dir(destination)?;
        for entry in fs::read_dir(source)? {
            let entry = entry?;
            copy_for_move_recursive(&entry.path(), &destination.join(entry.file_name()))?;
        }
        let _ = fs::set_permissions(destination, metadata.permissions());
        return Ok(());
    }
    fs::copy(source, destination)?;
    let _ = fs::set_permissions(destination, metadata.permissions());
    Ok(())
}

fn remove_existing(path: &Path) -> Result<(), FileOperationError> {
    let metadata = fs::symlink_metadata(path)?;

    if metadata.is_dir() {
        fs::remove_dir_all(path)?;
    } else {
        // Covers regular files and symlinks (nothing follows the link).
        fs::remove_file(path)?;
    }

    Ok(())
}

fn validate_name(name: &str) -> Result<(), FileOperationError> {
    if name.trim().is_empty()
        || name == "."
        || name == ".."
        || name.contains('/')
        || name.contains('\\')
    {
        return Err(FileOperationError::InvalidName(
            "Invalid destination name".to_string(),
        ));
    }

    Ok(())
}

const COPY_BUFFER_BYTES: usize = 64 * 1024;
const COPY_PROGRESS_INTERVAL: Duration = Duration::from_millis(50);

struct CopyProgressState<'a> {
    copied_bytes: u64,
    total_bytes: u64,
    last_percent: Option<u8>,
    last_emit: Instant,
    on_progress: &'a mut dyn FnMut(TransferByteProgress),
}

impl<'a> CopyProgressState<'a> {
    fn new(total_bytes: u64, on_progress: &'a mut dyn FnMut(TransferByteProgress)) -> Self {
        Self {
            copied_bytes: 0,
            total_bytes,
            last_percent: None,
            last_emit: Instant::now() - COPY_PROGRESS_INTERVAL,
            on_progress,
        }
    }

    fn emit(&mut self, force: bool) {
        let percent = if self.total_bytes == 0 {
            if force { 100 } else { 0 }
        } else {
            ((self.copied_bytes as u128 * 100) / (self.total_bytes as u128)).min(100) as u8
        };
        if !force
            && self.last_percent == Some(percent)
            && self.last_emit.elapsed() < COPY_PROGRESS_INTERVAL
        {
            return;
        }
        self.last_percent = Some(percent);
        self.last_emit = Instant::now();
        (self.on_progress)(TransferByteProgress {
            percent,
            copied_bytes: self.copied_bytes,
            total_bytes: self.total_bytes,
        });
    }

    fn add_bytes(&mut self, delta: u64) {
        if delta == 0 {
            return;
        }
        self.copied_bytes = self.copied_bytes.saturating_add(delta);
        self.emit(false);
    }
}

fn tree_size_bytes(path: &Path) -> Result<u64, FileOperationError> {
    let metadata = fs::symlink_metadata(path)?;
    if metadata.file_type().is_symlink() {
        return Err(FileOperationError::UnsupportedSymlink(
            path.display().to_string(),
        ));
    }
    if metadata.is_file() {
        return Ok(metadata.len());
    }
    if !metadata.is_dir() {
        return Err(FileOperationError::InvalidPath(
            "Unsupported file type".to_string(),
        ));
    }
    let mut total = 0u64;
    for entry in fs::read_dir(path)? {
        let entry = entry?;
        total = total.saturating_add(tree_size_bytes(&entry.path())?);
    }
    Ok(total)
}

fn copy_file_with_progress(
    source: &Path,
    destination: &Path,
    state: &mut CopyProgressState<'_>,
) -> Result<(), FileOperationError> {
    let mut input = fs::File::open(source)?;
    let mut output = fs::File::create(destination)?;
    let mut buf = vec![0u8; COPY_BUFFER_BYTES];

    loop {
        let n = input.read(&mut buf)?;
        if n == 0 {
            break;
        }
        output.write_all(&buf[..n])?;
        state.add_bytes(n as u64);
    }

    if let Ok(meta) = fs::metadata(source) {
        let _ = fs::set_permissions(destination, meta.permissions());
    }
    Ok(())
}

fn copy_directory_recursive(
    source: &Path,
    destination: &Path,
    state: &mut CopyProgressState<'_>,
) -> Result<(), FileOperationError> {
    fs::create_dir(destination)?;

    for entry in fs::read_dir(source)? {
        let entry = entry?;
        let source_path = entry.path();
        let destination_path = destination.join(entry.file_name());

        let metadata = fs::symlink_metadata(&source_path)?;

        if metadata.file_type().is_symlink() {
            return Err(FileOperationError::UnsupportedSymlink(
                source_path.display().to_string(),
            ));
        }

        if metadata.is_dir() {
            copy_directory_recursive(&source_path, &destination_path, state)?;
        } else if metadata.is_file() {
            copy_file_with_progress(&source_path, &destination_path, state)?;
        }
    }

    Ok(())
}

#[flutter_rust_bridge::frb]
pub fn copy_entry(
    source_path: std::string::String,
    destination_directory: std::string::String,
    new_name: std::string::String,
    overwrite: bool,
) -> Result<(), FileOperationError> {
    let mut noop = |_| {};
    copy_entry_impl(source_path, destination_directory, new_name, overwrite, &mut noop)
}

#[flutter_rust_bridge::frb]
pub fn copy_entry_stream(
    source_path: std::string::String,
    destination_directory: std::string::String,
    new_name: std::string::String,
    overwrite: bool,
    sink: crate::frb_generated::StreamSink<TransferByteProgress>,
) -> Result<(), FileOperationError> {
    let mut emit = |progress: TransferByteProgress| {
        let _ = sink.add(progress);
    };
    copy_entry_impl(source_path, destination_directory, new_name, overwrite, &mut emit)
}

fn copy_entry_impl(
    source_path: std::string::String,
    destination_directory: std::string::String,
    new_name: std::string::String,
    overwrite: bool,
    on_progress: &mut dyn FnMut(TransferByteProgress),
) -> Result<(), FileOperationError> {
    validate_name(&new_name)?;

    let source = PathBuf::from(source_path);
    let destination_dir = PathBuf::from(destination_directory);

    let metadata =
        fs::symlink_metadata(&source).map_err(|error| FileOperationError::Io(error.to_string()))?;

    if metadata.file_type().is_symlink() {
        return Err(FileOperationError::UnsupportedSymlink(
            source.display().to_string(),
        ));
    }

    if !destination_dir.is_dir() {
        return Err(FileOperationError::InvalidPath(
            "Destination folder not found".to_string(),
        ));
    }

    let destination = destination_dir.join(new_name);

    if destination == source {
        return Err(FileOperationError::InvalidPath(
            "Source and destination are the same".to_string(),
        ));
    }

    if metadata.is_dir() && (destination.starts_with(&source) || source.starts_with(&destination)) {
        return Err(FileOperationError::InvalidPath(
            "Invalid source and destination folders".to_string(),
        ));
    }

    if path_exists_no_follow(&destination) {
        if !overwrite {
            return Err(FileOperationError::DestinationExists(
                destination.display().to_string(),
            ));
        }

        let destination_metadata = fs::symlink_metadata(&destination)
            .map_err(|error| FileOperationError::Io(error.to_string()))?;

        // A regular file can simply be rewritten; directories and symlinks must
        // be removed first so their old contents cannot leak into the replacement.
        if metadata.is_dir()
            || destination_metadata.is_dir()
            || destination_metadata.file_type().is_symlink()
        {
            remove_existing(&destination)?;
        }
    }

    let total_bytes = tree_size_bytes(&source)?;
    let mut state = CopyProgressState::new(total_bytes, on_progress);
    state.emit(false);

    if metadata.is_dir() {
        copy_directory_recursive(&source, &destination, &mut state)?;
    } else if metadata.is_file() {
        copy_file_with_progress(&source, &destination, &mut state)?;
    } else {
        return Err(FileOperationError::InvalidPath(
            "Unsupported file type".to_string(),
        ));
    }

    state.emit(true);
    Ok(())
}

#[flutter_rust_bridge::frb]
pub fn move_entry(
    source_path: std::string::String,
    destination_directory: std::string::String,
    new_name: std::string::String,
    overwrite: bool,
) -> Result<(), FileOperationError> {
    validate_name(&new_name)?;

    let source = PathBuf::from(source_path);
    let destination_dir = PathBuf::from(destination_directory);

    let metadata =
        fs::symlink_metadata(&source).map_err(|error| FileOperationError::Io(error.to_string()))?;

    if !destination_dir.is_dir() {
        return Err(FileOperationError::InvalidPath(
            "Destination folder not found".to_string(),
        ));
    }

    let destination = destination_dir.join(new_name);

    if destination == source {
        return Err(FileOperationError::InvalidPath(
            "Source and destination are the same".to_string(),
        ));
    }

    if metadata.is_dir() && (destination.starts_with(&source) || source.starts_with(&destination)) {
        return Err(FileOperationError::InvalidPath(
            "Invalid source and destination folders".to_string(),
        ));
    }

    if path_exists_no_follow(&destination) {
        if !overwrite {
            return Err(FileOperationError::DestinationExists(
                destination.display().to_string(),
            ));
        }

        remove_existing(&destination)?;
    }

    move_path_with_fallback(&source, &destination)?;

    Ok(())
}

pub fn delete_entry(path: std::string::String) -> Result<(), std::string::String> {
    let target = Path::new(&path);

    let metadata = fs::symlink_metadata(target)
        .map_err(|error| format!("Item not found or not accessible: {error}"))?;

    let file_type = metadata.file_type();

    if file_type.is_dir() {
        fs::remove_dir(target).map_err(|error| {
            format!("Failed to delete folder. Make sure the folder is empty: {error}")
        })?;
    } else {
        fs::remove_file(target).map_err(|error| format!("Failed to delete file: {error}"))?;
    }

    Ok(())
}

pub fn delete_entry_recursive(path: std::string::String) -> Result<(), std::string::String> {
    let target = Path::new(&path);

    let metadata = fs::symlink_metadata(target)
        .map_err(|error| format!("Item not found or not accessible: {error}"))?;

    let file_type = metadata.file_type();

    if file_type.is_symlink() || file_type.is_file() {
        fs::remove_file(target).map_err(|error| format!("Failed to delete file: {error}"))?;
    } else if file_type.is_dir() {
        fs::remove_dir_all(target)
            .map_err(|error| format!("Failed to delete folder and its contents: {error}"))?;
    } else {
        return Err("Unsupported item type".to_string());
    }

    Ok(())
}

pub fn rename_entry(
    source_path: std::string::String,
    new_name: std::string::String,
) -> Result<std::string::String, std::string::String> {
    let source = Path::new(&source_path);

    if !path_exists_no_follow(source) {
        return Err(format!("File or folder not found: {source_path}"));
    }

    let name = new_name.trim();

    if name.is_empty() {
        return Err("New name cannot be empty".to_string());
    }

    if name == "." || name == ".." || name.contains('/') || name.contains('\\') {
        return Err("Invalid new name".to_string());
    }

    let parent = source.parent().ok_or("Cannot determine parent directory")?;

    let destination = parent.join(name);

    if source == destination {
        return Ok(destination.to_string_lossy().into_owned());
    }

    if path_exists_no_follow(&destination) {
        return Err(format!("Name '{}' is already in use", name));
    }

    fs::rename(source, &destination).map_err(|error| format!("Failed to rename: {error}"))?;

    Ok(destination.to_string_lossy().into_owned())
}

pub fn create_directory(
    parent_path: std::string::String,
    directory_name: std::string::String,
) -> Result<std::string::String, std::string::String> {
    let parent = Path::new(&parent_path);

    if !parent.exists() {
        return Err(format!("Parent directory not found: {parent_path}"));
    }

    if !parent.is_dir() {
        return Err("Parent path is not a directory".to_string());
    }

    let name = directory_name.trim();

    if name.is_empty() {
        return Err("Folder name cannot be empty".to_string());
    }

    if name == "." || name == ".." || name.contains('/') || name.contains('\\') {
        return Err("Invalid folder name".to_string());
    }

    let new_path = parent.join(name);

    fs::create_dir(&new_path).map_err(|error| format!("Failed to create folder: {error}"))?;

    Ok(new_path.to_string_lossy().into_owned())
}

pub fn list_directory(path: std::string::String) -> Result<Vec<FileEntry>, std::string::String> {
    let directory = Path::new(&path);
    if !directory.exists() {
        return Err(format!("Path not found: {}", path));
    }

    if !directory.is_dir() {
        return Err(format!("Path is not a directory: {}", path));
    }

    let entries = fs::read_dir(directory).map_err(|err| err.to_string())?;

    let mut result = Vec::new();
    for entry in entries {
        // A single broken entry — a stale FUSE mount, a vanished file, a
        // permission trap — must not fail the whole directory. Every other
        // file manager shows the rest and skips the broken one.
        let entry = match entry {
            Ok(entry) => entry,
            Err(_) => continue,
        };

        let item_path = entry.path();
        let metadata = match entry.metadata() {
            Ok(metadata) => metadata,
            Err(_) => continue,
        };

        let name = entry.file_name().to_string_lossy().into_owned();
        let path = item_path.to_string_lossy().into_owned();

        result.push(entry_from_metadata(name, path, &metadata));
    }

    result.sort_by_cached_key(|entry| (!entry.is_directory, entry.name.to_lowercase()));

    Ok(result)
}

pub fn open_file(path: String) -> Result<(), String> {
    let file_path = Path::new(&path);

    if !file_path.exists() {
        return Err(format!("File not found: {path}"));
    }

    if !file_path.is_file() {
        return Err(format!("Path is not a file: {path}"));
    }

    Command::new("xdg-open")
        .arg(file_path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|error| format!("Failed to run xdg-open: {error}"))?;

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn workspace(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "defile_file_entry_test_{tag}_{}",
            std::process::id()
        ));
        fs::remove_dir_all(&dir).ok();
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn path_string(path: &Path) -> std::string::String {
        path.to_string_lossy().into_owned()
    }

    #[test]
    fn copy_refuses_to_replace_without_overwrite() {
        let dir = workspace("copy_no_overwrite");
        let source = dir.join("index.html");
        let destination_dir = dir.join("dest");
        fs::create_dir_all(&destination_dir).unwrap();
        fs::write(&source, "new").unwrap();
        fs::write(destination_dir.join("index.html"), "old").unwrap();

        let result = copy_entry(
            path_string(&source),
            path_string(&destination_dir),
            "index.html".to_string(),
            false,
        );

        assert!(matches!(
            result,
            Err(FileOperationError::DestinationExists(_))
        ));
        assert_eq!(
            fs::read_to_string(destination_dir.join("index.html")).unwrap(),
            "old"
        );

        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn copy_replaces_existing_file_when_overwrite_is_set() {
        let dir = workspace("copy_overwrite_file");
        let source = dir.join("index.html");
        let destination_dir = dir.join("dest");
        fs::create_dir_all(&destination_dir).unwrap();
        fs::write(&source, "new content").unwrap();
        fs::write(destination_dir.join("index.html"), "old content").unwrap();

        copy_entry(
            path_string(&source),
            path_string(&destination_dir),
            "index.html".to_string(),
            true,
        )
        .unwrap();

        assert_eq!(
            fs::read_to_string(destination_dir.join("index.html")).unwrap(),
            "new content"
        );
        // Copy keeps the source in place.
        assert_eq!(fs::read_to_string(&source).unwrap(), "new content");

        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn copy_replaces_directory_without_leaving_stale_children() {
        let dir = workspace("copy_overwrite_dir");
        let source = dir.join("project");
        let destination_dir = dir.join("dest");
        fs::create_dir_all(source.join("new")).unwrap();
        fs::create_dir_all(destination_dir.join("project/old")).unwrap();
        fs::write(source.join("index.html"), "new").unwrap();
        fs::write(destination_dir.join("project/old/stale.txt"), "stale").unwrap();

        copy_entry(
            path_string(&source),
            path_string(&destination_dir),
            "project".to_string(),
            true,
        )
        .unwrap();

        assert!(destination_dir.join("project/index.html").is_file());
        assert!(destination_dir.join("project/new").is_dir());
        assert!(!destination_dir.join("project/old").exists());

        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn move_replaces_existing_file_and_removes_source() {
        let dir = workspace("move_overwrite");
        let source = dir.join("index.html");
        let destination_dir = dir.join("dest");
        fs::create_dir_all(&destination_dir).unwrap();
        fs::write(&source, "new").unwrap();
        fs::write(destination_dir.join("index.html"), "old").unwrap();

        move_entry(
            path_string(&source),
            path_string(&destination_dir),
            "index.html".to_string(),
            true,
        )
        .unwrap();

        assert_eq!(
            fs::read_to_string(destination_dir.join("index.html")).unwrap(),
            "new"
        );
        assert!(!source.exists());

        fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn copy_onto_itself_is_rejected_without_touching_the_file() {
        let dir = workspace("copy_self");
        let source = dir.join("index.html");
        fs::write(&source, "keep me").unwrap();

        let result = copy_entry(
            path_string(&source),
            path_string(&dir),
            "index.html".to_string(),
            true,
        );

        assert!(matches!(result, Err(FileOperationError::InvalidPath(_))));
        assert_eq!(fs::read_to_string(&source).unwrap(), "keep me");

        fs::remove_dir_all(&dir).ok();
    }

    #[cfg(unix)]
    #[test]
    fn broken_symlink_can_be_renamed_and_blocks_collision() {
        let dir = workspace("broken_symlink");
        let broken = dir.join("dangling");
        std::os::unix::fs::symlink(dir.join("missing_target"), &broken).unwrap();

        let renamed = rename_entry(path_string(&broken), "renamed_link".to_string()).unwrap();
        assert_eq!(Path::new(&renamed).file_name().unwrap(), "renamed_link");
        assert!(path_exists_no_follow(Path::new(&renamed)));

        let regular = dir.join("real.txt");
        fs::write(&regular, "data").unwrap();
        let conflict = rename_entry(path_string(&regular), "renamed_link".to_string());
        assert!(conflict.is_err());

        fs::remove_dir_all(&dir).ok();
    }
}
