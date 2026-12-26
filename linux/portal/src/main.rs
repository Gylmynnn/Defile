use std::collections::HashMap;
use std::env;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixListener;
use std::path::{Path, PathBuf};
use std::process::{ExitCode, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;

use async_io::{Async, Timer};
use async_process::{Child, Command};
use async_signal::{Signal, Signals};
use futures_lite::future::{self, FutureExt};
use futures_lite::io::{split, AsyncBufReadExt, AsyncWriteExt, BufReader};
use futures_lite::StreamExt;
use serde::{Deserialize, Serialize};
use zbus::connection::Builder;
use zbus::zvariant::{OwnedObjectPath, OwnedValue, Value};
use zbus::{interface, ObjectServer};

const BUS_NAME: &str = "org.freedesktop.impl.portal.desktop.defile";
const OBJECT_PATH: &str = "/org/freedesktop/portal/desktop";

static REQUEST_SEQ: AtomicU64 = AtomicU64::new(1);

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct PickerRequest {
    handle_path: String,
    app_id: String,
    is_directory_mode: bool,
    multiple: bool,
    accept_label: String,
    dialog_title: String,
    current_folder: Option<String>,
    save_mode: bool,
    suggested_name: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PickerResponse {
    response: u32,
    #[serde(default)]
    uris: Vec<String>,
    #[serde(default = "default_true")]
    writable: bool,
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Serialize)]
struct CloseMessage {
    #[serde(rename = "type")]
    kind: &'static str,
}

struct SocketGuard(PathBuf);

impl Drop for SocketGuard {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

struct RequestObjectGuard {
    server: ObjectServer,
    handle: OwnedObjectPath,
    removed: bool,
}

impl RequestObjectGuard {
    async fn remove(mut self) {
        self.removed = true;
        let _ = self.server.remove::<RequestObject, _>(&self.handle).await;
    }
}

impl Drop for RequestObjectGuard {
    fn drop(&mut self) {
        if !self.removed {
            let server = self.server.clone();
            let handle = self.handle.clone();
            std::thread::spawn(move || {
                async_io::block_on(async move {
                    let _ = server.remove::<RequestObject, _>(&handle).await;
                });
            });
        }
    }
}

struct RequestObject {
    cancel_tx: async_channel::Sender<()>,
}

#[interface(name = "org.freedesktop.impl.portal.Request")]
impl RequestObject {
    async fn close(&self) {
        let _ = self.cancel_tx.try_send(());
    }
}

struct FileChooserBackend {
    picker_bin: PathBuf,
}

#[interface(name = "org.freedesktop.impl.portal.FileChooser")]
impl FileChooserBackend {
    async fn open_file(
        &self,
        handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        title: String,
        options: HashMap<String, OwnedValue>,
        #[zbus(object_server)] server: &ObjectServer,
    ) -> (u32, HashMap<String, OwnedValue>) {
        let mut directory_mode = get_bool(&options, "directory");
        if get_string(&options, "mode").as_deref() == Some("opendirectory") {
            directory_mode = true;
        }
        let multiple = get_bool(&options, "multiple");
        let accept_label = get_string(&options, "accept_label").unwrap_or_default();
        let current_folder = options
            .get("current_folder")
            .and_then(decode_path_option)
            .filter(|path| Path::new(path).is_dir());

        let request = PickerRequest {
            handle_path: handle.to_string(),
            app_id,
            is_directory_mode: directory_mode,
            multiple,
            accept_label,
            dialog_title: title,
            current_folder,
            save_mode: false,
            suggested_name: None,
        };

        self.run_request(handle, request, server).await
    }

    async fn save_file(
        &self,
        handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        title: String,
        options: HashMap<String, OwnedValue>,
        #[zbus(object_server)] server: &ObjectServer,
    ) -> (u32, HashMap<String, OwnedValue>) {
        let mut suggested = get_string(&options, "current_name");
        let mut current_folder = None;

        if let Some(existing) = options.get("current_file").and_then(decode_path_option) {
            let path = Path::new(&existing);
            if suggested.is_none() {
                suggested = path
                    .file_name()
                    .and_then(|name| name.to_str())
                    .map(ToOwned::to_owned);
            }
            if let Some(parent) = path.parent().and_then(|p| p.to_str()) {
                if !parent.is_empty() {
                    current_folder = Some(parent.to_owned());
                }
            }
        }

        if let Some(folder) = options
            .get("current_folder")
            .and_then(decode_path_option)
            .filter(|path| Path::new(path).is_dir())
        {
            current_folder = Some(folder);
        }

        let accept_label = get_string(&options, "accept_label").unwrap_or_default();

        let request = PickerRequest {
            handle_path: handle.to_string(),
            app_id,
            is_directory_mode: false,
            multiple: false,
            accept_label,
            dialog_title: title,
            current_folder,
            save_mode: true,
            suggested_name: suggested,
        };

        self.run_request(handle, request, server).await
    }
}

impl FileChooserBackend {
    async fn run_request(
        &self,
        handle: OwnedObjectPath,
        request: PickerRequest,
        server: &ObjectServer,
    ) -> (u32, HashMap<String, OwnedValue>) {
        let (cancel_tx, cancel_rx) = async_channel::bounded::<()>(1);
        if let Err(err) = server.at(&handle, RequestObject { cancel_tx }).await {
            eprintln!("defile-portal: failed to register request object {handle}: {err}");
            return cancelled_response();
        }
        let guard = RequestObjectGuard {
            server: server.clone(),
            handle: handle.clone(),
            removed: false,
        };

        let result = self.serve_picker(&request, cancel_rx).await;
        guard.remove().await;
        result
    }

    async fn serve_picker(
        &self,
        request: &PickerRequest,
        cancel_rx: async_channel::Receiver<()>,
    ) -> (u32, HashMap<String, OwnedValue>) {
        let socket_path = make_socket_path();
        let _ = fs::remove_file(&socket_path);
        let std_listener = match UnixListener::bind(&socket_path) {
            Ok(listener) => listener,
            Err(err) => {
                eprintln!(
                    "defile-portal: failed to bind socket {}: {err}",
                    socket_path.display()
                );
                return cancelled_response();
            }
        };
        let _socket_guard = SocketGuard(socket_path.clone());
        let _ = fs::set_permissions(&socket_path, fs::Permissions::from_mode(0o600));

        let listener = match Async::new(std_listener) {
            Ok(listener) => listener,
            Err(err) => {
                eprintln!("defile-portal: failed to create async listener: {err}");
                return cancelled_response();
            }
        };

        let mut cmd = Command::new(&self.picker_bin);
        cmd.arg("--portal-pick")
            .arg(&socket_path)
            .stdin(Stdio::null())
            .stdout(Stdio::inherit())
            .stderr(Stdio::inherit())
            .kill_on_drop(true);

        let mut child = match cmd.spawn() {
            Ok(child) => child,
            Err(err) => {
                eprintln!(
                    "defile-portal: failed to launch picker {}: {err}",
                    self.picker_bin.display()
                );
                return cancelled_response();
            }
        };

        enum AcceptOutcome {
            Connected(std::io::Result<Async<std::os::unix::net::UnixStream>>),
            Cancelled,
            ChildExited,
        }

        let accept_fut = async {
            let res = listener
                .read_with(|inner| inner.accept())
                .await
                .and_then(|(stream, _addr)| Async::new(stream));
            AcceptOutcome::Connected(res)
        };
        let cancel_fut = async {
            let _ = cancel_rx.recv().await;
            AcceptOutcome::Cancelled
        };
        let exit_fut = async {
            let _ = child.status().await;
            AcceptOutcome::ChildExited
        };

        let stream = match accept_fut.or(cancel_fut).or(exit_fut).await {
            AcceptOutcome::Connected(Ok(stream)) => stream,
            AcceptOutcome::Connected(Err(err)) => {
                eprintln!("defile-portal: accept failed: {err}");
                reap_child(child, true);
                return cancelled_response();
            }
            AcceptOutcome::Cancelled => {
                reap_child(child, true);
                return cancelled_response();
            }
            AcceptOutcome::ChildExited => {
                return cancelled_response();
            }
        };

        let mut payload = match serde_json::to_vec(request) {
            Ok(bytes) => bytes,
            Err(err) => {
                eprintln!("defile-portal: failed to serialize request: {err}");
                reap_child(child, true);
                return cancelled_response();
            }
        };
        payload.push(b'\n');

        let mut writer = stream;
        if let Err(err) = writer.write_all(&payload).await {
            eprintln!("defile-portal: failed to send request to picker: {err}");
            reap_child(child, true);
            return cancelled_response();
        }
        if let Err(err) = writer.flush().await {
            eprintln!("defile-portal: failed to flush request to picker: {err}");
            reap_child(child, true);
            return cancelled_response();
        }

        let (reader_half, mut writer_half) = split(writer);

        enum PickerOutcome {
            Line(Option<String>),
            Cancelled,
            ChildExited,
        }

        let read_fut = async {
            let mut reader = BufReader::new(reader_half);
            let mut line = String::new();
            match reader.read_line(&mut line).await {
                Ok(0) | Err(_) => PickerOutcome::Line(None),
                Ok(_) => PickerOutcome::Line(Some(line)),
            }
        };
        let cancel_fut = async {
            let _ = cancel_rx.recv().await;
            PickerOutcome::Cancelled
        };
        let exit_fut = async {
            let _ = child.status().await;
            PickerOutcome::ChildExited
        };

        match read_fut.or(cancel_fut).or(exit_fut).await {
            PickerOutcome::Line(Some(line)) => {
                let reply = parse_picker_response(&line);
                // Reap the picker asynchronously so the D-Bus caller unblocks immediately.
                reap_child(child, false);
                reply
            }
            PickerOutcome::Line(None) => {
                reap_child(child, false);
                cancelled_response()
            }
            PickerOutcome::Cancelled => {
                if let Ok(mut msg) = serde_json::to_vec(&CloseMessage { kind: "close" }) {
                    msg.push(b'\n');
                    let _ = writer_half.write_all(&msg).await;
                    let _ = writer_half.flush().await;
                }
                reap_child(child, true);
                cancelled_response()
            }
            PickerOutcome::ChildExited => cancelled_response(),
        }
    }
}

fn parse_picker_response(line: &str) -> (u32, HashMap<String, OwnedValue>) {
    let parsed: PickerResponse = match serde_json::from_str(line.trim()) {
        Ok(resp) => resp,
        Err(err) => {
            eprintln!("defile-portal: invalid response from picker: {err}");
            return cancelled_response();
        }
    };

    if parsed.response != 0 {
        return (parsed.response, HashMap::new());
    }

    let mut results = HashMap::new();
    if let Ok(uris_value) = OwnedValue::try_from(Value::from(parsed.uris)) {
        results.insert("uris".to_owned(), uris_value);
    }
    if let Ok(writable_value) = OwnedValue::try_from(Value::from(parsed.writable)) {
        results.insert("writable".to_owned(), writable_value);
    }
    (0, results)
}

fn cancelled_response() -> (u32, HashMap<String, OwnedValue>) {
    (1, HashMap::new())
}

fn reap_child(mut child: Child, force_soon: bool) {
    std::thread::spawn(move || {
        async_io::block_on(async move {
            let timeout = if force_soon {
                Duration::from_millis(500)
            } else {
                Duration::from_secs(5)
            };

            let finished = async {
                let _ = child.status().await;
                true
            }
            .or(async {
                Timer::after(timeout).await;
                false
            })
            .await;

            if !finished {
                let _ = child.kill();
                let _ = child.status().await;
            }
        });
    });
}

fn make_socket_path() -> PathBuf {
    let base = env::var_os("XDG_RUNTIME_DIR")
        .filter(|val| !val.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(env::temp_dir);
    let seq = REQUEST_SEQ.fetch_add(1, Ordering::Relaxed);
    base.join(format!("defile-portal-{}-{seq}.sock", std::process::id()))
}

fn get_bool(options: &HashMap<String, OwnedValue>, key: &str) -> bool {
    options
        .get(key)
        .and_then(|val| bool::try_from(val).ok())
        .unwrap_or(false)
}

fn get_string(options: &HashMap<String, OwnedValue>, key: &str) -> Option<String> {
    options
        .get(key)
        .and_then(|val| <&str>::try_from(val).ok().map(ToOwned::to_owned))
}

fn decode_path_option(option: &OwnedValue) -> Option<String> {
    if let Ok(s) = <&str>::try_from(option) {
        let cleaned = s.replace('\0', "");
        return if cleaned.is_empty() {
            None
        } else {
            Some(cleaned)
        };
    }

    if let Value::Array(arr) = &**option {
        let mut trimmed = Vec::with_capacity(arr.len());
        for item in arr.iter() {
            if let Value::U8(b) = item {
                if *b != 0 {
                    trimmed.push(*b);
                }
            } else {
                return None;
            }
        }
        let path = String::from_utf8(trimmed).ok()?;
        return if path.is_empty() { None } else { Some(path) };
    }

    None
}

fn parse_exec_arg() -> Option<PathBuf> {
    let mut args = env::args_os().skip(1);
    while let Some(arg) = args.next() {
        if arg == "--exec" {
            return args.next().map(PathBuf::from);
        }
        if let Some(s) = arg.to_str() {
            if let Some(rest) = s.strip_prefix("--exec=") {
                if !rest.is_empty() {
                    return Some(PathBuf::from(rest));
                }
            }
        }
    }
    None
}

fn resolve_picker_bin() -> PathBuf {
    if let Some(explicit) = parse_exec_arg() {
        return explicit;
    }
    if let Some(from_env) = env::var_os("DEFILE_PICKER_BIN").filter(|v| !v.is_empty()) {
        return PathBuf::from(from_env);
    }

    if let Ok(exe) = env::current_exe() {
        if let Some(dir) = exe.parent() {
            let sibling = dir.join("defile");
            if is_executable(&sibling) {
                return sibling;
            }
        }
    }

    let mut candidates = vec![
        PathBuf::from("/opt/defile/defile"),
        PathBuf::from("/usr/bin/defile"),
    ];
    if let Some(home) = env::var_os("HOME") {
        let home = PathBuf::from(home);
        candidates.push(home.join(".local/opt/defile/Defile.AppImage"));
        candidates.push(home.join(".local/bin/defile"));
    }

    for candidate in candidates {
        if is_executable(&candidate) {
            return candidate;
        }
    }

    PathBuf::from("defile")
}

fn is_executable(path: &Path) -> bool {
    fs::metadata(path)
        .map(|meta| meta.is_file() && (meta.permissions().mode() & 0o111 != 0))
        .unwrap_or(false)
}

fn main() -> ExitCode {
    let picker_bin = resolve_picker_bin();

    let result = async_io::block_on(async move {
        let backend = FileChooserBackend { picker_bin };

        // Export the object before claiming the bus name so xdg-desktop-portal's
        // immediate introspection always sees org.freedesktop.impl.portal.FileChooser.
        let _connection = Builder::session()?
            .serve_at(OBJECT_PATH, backend)?
            .name(BUS_NAME)?
            .build()
            .await?;

        let mut signals = Signals::new([Signal::Term, Signal::Int])?;
        let wait_signal = async {
            let _ = signals.next().await;
        };
        wait_signal.or(future::pending::<()>()).await;
        Ok::<(), Box<dyn std::error::Error>>(())
    });

    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("defile-portal: {err}");
            ExitCode::FAILURE
        }
    }
}
