//! Build script compiling plain GLSL 450 shaders to SPIR-V via `glslangValidator`.

use std::env;
use std::path::PathBuf;
use std::process::{Command, ExitCode};

fn compile_shader(src: &PathBuf, dst: &PathBuf) -> Result<(), String> {
    let status = Command::new("glslangValidator")
        .arg("-V")
        .arg("--target-env")
        .arg("vulkan1.2")
        .arg("-o")
        .arg(dst)
        .arg(src)
        .status()
        .map_err(|e| format!("failed to run glslangValidator on {}: {e}", src.display()))?;

    if !status.success() {
        return Err(format!(
            "glslangValidator failed for {} (exit {status})",
            src.display()
        ));
    }
    Ok(())
}

fn main() -> ExitCode {
    let manifest_dir = match env::var("CARGO_MANIFEST_DIR") {
        Ok(dir) => PathBuf::from(dir),
        Err(e) => {
            eprintln!("error: CARGO_MANIFEST_DIR missing: {e}");
            return ExitCode::FAILURE;
        }
    };
    let out_dir = match env::var("OUT_DIR") {
        Ok(dir) => PathBuf::from(dir),
        Err(e) => {
            eprintln!("error: OUT_DIR missing: {e}");
            return ExitCode::FAILURE;
        }
    };
    let shader_dir = manifest_dir.join("..").join("..").join("shaders");

    for name in ["cave.vert", "cave.frag"] {
        let src = shader_dir.join(name);
        let dst = out_dir.join(format!("{name}.spv"));
        println!("cargo:rerun-if-changed={}", src.display());
        if let Err(err) = compile_shader(&src, &dst) {
            eprintln!("error: {err}");
            return ExitCode::FAILURE;
        }
    }
    ExitCode::SUCCESS
}
