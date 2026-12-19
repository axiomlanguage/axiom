//! The compiler is linked only into the command-line executable.
//! It owns the process streams and may exit. It is never a library service.
use std::{
    ffi::{c_char, c_int, CString},
    process::ExitCode,
};

#[cfg(all(target_os = "linux", target_arch = "x86_64"))]
core::arch::global_asm!(
    include_str!(concat!(env!("OUT_DIR"), "/driver.s")),
    options(raw, att_syntax)
);
#[cfg(all(target_os = "linux", target_arch = "aarch64"))]
core::arch::global_asm!(
    include_str!(concat!(env!("OUT_DIR"), "/driver.s")),
    options(raw)
);

extern "C" {
    fn axiom_process(argc: c_int, argv: *const *const c_char) -> c_int;
}

pub(super) fn run(args: &[String]) -> ExitCode {
    let argv: Vec<_> = std::iter::once("axiomc")
        .chain(args.iter().map(String::as_str))
        .map(|s| CString::new(s).expect("OS arguments never contain NUL"))
        .collect();
    let Ok(argc) = c_int::try_from(argv.len()) else {
        return ExitCode::from(2);
    };
    let mut pointers: Vec<_> = argv.iter().map(|arg| arg.as_ptr()).collect();
    pointers.push(std::ptr::null());
    // SAFETY: called exactly once from main before starting other work.
    // The C entry reads argc strings, all owned by argv until return.
    // The trailing null pointer is outside argc. No pointer is reused.
    let status = unsafe { axiom_process(argc, pointers.as_ptr()) };
    ExitCode::from(status as u8)
}
