use super::*;

// The screens.

/// setup.axiom, read once.
pub(super) struct Screens {
    pub(super) analysis: Analysis,
    pub(super) colour: bool,
}

impl Screens {
    pub(super) fn new() -> Self {
        Screens {
            analysis: analyze(vec![Source {
                uri: SCREENS_URI.into(),
                text: SCREENS.into(),
                group: None,
            }]),
            colour: env::var_os("NO_COLOR").is_none(),
        }
    }
    /// The screen `name` with the fields the program gives, as the terminal shows it.
    pub(super) fn draw(&self, name: &str, given: &[Given]) -> String {
        let text = match render_given(
            &self.analysis,
            SCREENS_URI,
            Some(name),
            "axiom:///terminal.axiom",
            Some("Terminal"),
            given,
        ) {
            Ok(rendered) => rendered.text,
            Err(why) => format!("  {why}\n"),
        };
        if self.colour {
            text
        } else {
            plain(&text)
        }
    }
}

/// A text without the colours of ANSI (`NO_COLOR`).
pub(super) fn plain(text: &str) -> String {
    let mut out = String::new();
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\u{1b}' && chars.peek() == Some(&'[') {
            chars.next();
            for c in chars.by_ref() {
                if c.is_ascii_alphabetic() {
                    break;
                }
            }
        } else {
            out.push(c);
        }
    }
    out
}

/// The terminal while a screen is shown: keys are read one at a time and not echoed.
pub(super) struct Tty {
    file: File,
    saved: libc::termios,
    /// The lines the last screen took, so the next one is drawn over it.
    pub(super) drawn: usize,
}

impl Tty {
    pub(super) fn open() -> io::Result<Tty> {
        let file = OpenOptions::new().read(true).write(true).open("/dev/tty")?;
        let fd = file.as_raw_fd();
        // SAFETY: termios is plain data, filled by tcgetattr before it is read.
        let mut saved: libc::termios = unsafe { std::mem::zeroed() };
        if unsafe { libc::tcgetattr(fd, &mut saved) } != 0 {
            return Err(io::Error::last_os_error());
        }
        let mut raw = saved;
        raw.c_lflag &= !(libc::ICANON | libc::ECHO | libc::ISIG);
        raw.c_cc[libc::VMIN] = 1;
        raw.c_cc[libc::VTIME] = 0;
        if unsafe { libc::tcsetattr(fd, libc::TCSANOW, &raw) } != 0 {
            return Err(io::Error::last_os_error());
        }
        let mut tty = Tty {
            file,
            saved,
            drawn: 0,
        };
        let _ = tty.file.write_all(b"\x1b[?25l");
        Ok(tty)
    }
    /// Draws a screen over the one before.
    pub(super) fn show(&mut self, screen: &str) {
        let mut out = String::new();
        if self.drawn > 0 {
            out.push_str(&format!("\x1b[{}A\r\x1b[J", self.drawn));
        }
        out.push_str(screen);
        self.drawn = screen.matches('\n').count();
        let _ = self.file.write_all(out.as_bytes());
        let _ = self.file.flush();
    }
    /// What the next key sent; `flow::key` says which key it is. Nothing to read is
    /// the same as Ctrl-D.
    pub(super) fn read(&mut self) -> String {
        let mut buf = [0u8; 8];
        let n = self.file.read(&mut buf).unwrap_or(0);
        if n == 0 {
            return "\u{4}".into();
        }
        let mut bytes = buf[..n].to_vec();
        // An arrow comes as ESC [ A; a lone ESC is quit. Wait a moment for the rest.
        if bytes == [0x1b] && self.ready(50) {
            let more = self.file.read(&mut buf).unwrap_or(0);
            bytes.extend_from_slice(&buf[..more]);
        }
        String::from_utf8_lossy(&bytes).into_owned()
    }
    /// Whether more bytes come within `ms`. With select, not poll: macOS answers poll on
    /// /dev/tty at once with POLLNVAL, which read as "more" left a lone Esc waiting.
    fn ready(&self, ms: i32) -> bool {
        let fd = self.file.as_raw_fd();
        // SAFETY: fd_set is plain data, cleared by FD_ZERO before use; fd is open.
        unsafe {
            let mut set: libc::fd_set = std::mem::zeroed();
            libc::FD_ZERO(&mut set);
            libc::FD_SET(fd, &mut set);
            let mut wait = libc::timeval {
                tv_sec: 0,
                tv_usec: (ms * 1000).into(),
            };
            libc::select(
                fd + 1,
                &mut set,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                &mut wait,
            ) > 0
                && libc::FD_ISSET(fd, &set)
        }
    }
}

impl Drop for Tty {
    fn drop(&mut self) {
        let _ = self.file.write_all(b"\x1b[?25h");
        let _ = self.file.flush();
        unsafe { libc::tcsetattr(self.file.as_raw_fd(), libc::TCSANOW, &self.saved) };
    }
}
