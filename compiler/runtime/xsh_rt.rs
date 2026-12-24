// xsh_rt.rs — Zero-dependency Rust std runtime for xshc (-rs / -emit-rs backend)
#![allow(unused_variables, unused_mut, unused_assignments, dead_code, non_snake_case, unreachable_code)]

use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::path::Path;
use std::process::{Command, Stdio};
use std::rc::Rc;

#[derive(Clone, Debug)]
pub enum XVal {
    Void,
    Int(i64),
    Float(f64),
    Str(Rc<[u8]>),
    Sym(Rc<[u8]>),
    List(Rc<Vec<XVal>>),
    Lambda(Rc<XClosure>),
}

pub type XClosureFn = fn(&mut XCtx, &[XVal], &[XVal]) -> Result<XVal, String>;

/// A lambda: its code, and copies of the outer variables it uses.
#[derive(Debug)]
pub struct XClosure {
    pub func: XClosureFn,
    pub arity: usize,
    pub variadic: bool,
    pub bare_ellipsis: bool,
    pub params: &'static str,
    pub caps: Vec<XVal>,
}

pub struct XCtx {
    pub last_exit_code: i64,
    pub args: Vec<String>,
    pub script_dir: String,
    pub funcs: HashMap<&'static str, XVal>,
}

impl XCtx {
    pub fn new() -> Self {
        let raw_args: Vec<String> = env::args().collect();
        let script_dir = raw_args
            .first()
            .and_then(|p| fs::canonicalize(p).ok())
            .and_then(|p| p.parent().map(|d| d.to_string_lossy().into_owned()))
            .unwrap_or_else(|| ".".to_string());
        let _ = env::set_var("XSH_SCRIPT_DIR", &script_dir);
        let args = if raw_args.len() > 1 { raw_args[1..].to_vec() } else { Vec::new() };
        XCtx {
            last_exit_code: 0,
            args,
            script_dir,
            funcs: HashMap::new(),
        }
    }
}

pub fn xval_void() -> XVal { XVal::Void }
pub fn xval_int(i: i64) -> XVal { XVal::Int(i) }
pub fn xval_float(f: f64) -> XVal { XVal::Float(f) }
pub fn xval_str(s: &[u8]) -> XVal { XVal::Str(Rc::from(s)) }
pub fn xval_sym(s: &[u8]) -> XVal { XVal::Sym(Rc::from(s)) }
pub fn xval_list(xs: Vec<XVal>) -> XVal { XVal::List(Rc::new(xs)) }

pub fn xval_lambda(func: XClosureFn, arity: usize, variadic: u8, bare_ellipsis: u8, params: &'static str, caps: Vec<XVal>) -> XVal {
    XVal::Lambda(Rc::new(XClosure { func, arity, variadic: variadic != 0, bare_ellipsis: bare_ellipsis != 0, params, caps }))
}

pub fn xval_to_bytes(v: &XVal) -> Vec<u8> {
    match v {
        XVal::Void => Vec::new(),
        XVal::Int(i) => i.to_string().into_bytes(),
        XVal::Float(f) => format!("{}", f).into_bytes(),
        XVal::Str(b) | XVal::Sym(b) => b.to_vec(),
        XVal::List(xs) => {
            let mut out = Vec::new();
            out.push(b'{');
            for (idx, el) in xs.iter().enumerate() {
                if idx > 0 { out.push(b' '); }
                out.extend_from_slice(&xval_to_bytes(el));
            }
            out.push(b'}');
            out
        }
        XVal::Lambda(l) => format!("{{{} | ...}}", l.params).into_bytes(),
    }
}

pub fn xval_to_string(v: &XVal) -> String {
    String::from_utf8_lossy(&xval_to_bytes(v)).into_owned()
}

pub fn xval_to_int(v: &XVal, op: &str) -> Result<i64, String> {
    match v {
        XVal::Int(i) => Ok(*i),
        XVal::Float(f) => Ok(*f as i64),
        XVal::Str(b) | XVal::Sym(b) => {
            let s = std::str::from_utf8(b).unwrap_or("").trim();
            s.parse::<i64>().map_err(|_| format!("{}: '{}' is not an integer", op, s))
        }
        _ => Err(format!("{}: expected integer", op)),
    }
}

pub fn xval_to_float(v: &XVal, op: &str) -> Result<f64, String> {
    match v {
        XVal::Int(i) => Ok(*i as f64),
        XVal::Float(f) => Ok(*f),
        XVal::Str(b) | XVal::Sym(b) => {
            let s = std::str::from_utf8(b).unwrap_or("").trim();
            s.parse::<f64>().map_err(|_| format!("{}: '{}' is not a float", op, s))
        }
        _ => Err(format!("{}: expected float", op)),
    }
}

pub fn xval_to_list(v: &XVal, op: &str) -> Result<Rc<Vec<XVal>>, String> {
    match v {
        XVal::List(xs) => Ok(Rc::clone(xs)),
        _ => Err(format!("{}: expected a list, got {}", op, xsh_typeof_str(v))),
    }
}

pub fn xsh_typeof_str(v: &XVal) -> &'static str {
    match v {
        XVal::Void => "void",
        XVal::Int(_) => "symbol",
        XVal::Float(_) => "string",
        XVal::Str(_) => "string",
        XVal::Sym(_) => "symbol",
        XVal::List(_) => "list",
        XVal::Lambda(_) => "lambda",
    }
}

pub fn xsh_eq_vals(a: &XVal, b: &XVal) -> bool {
    match (a, b) {
        (XVal::List(la), XVal::List(lb)) => {
            la.len() == lb.len() && la.iter().zip(lb.iter()).all(|(x, y)| xsh_eq_vals(x, y))
        }
        (XVal::List(_), _) | (_, XVal::List(_)) => false,
        (XVal::Lambda(la), XVal::Lambda(lb)) => {
            la.func as usize == lb.func as usize && la.caps.iter().zip(lb.caps.iter()).all(|(x, y)| xsh_eq_vals(x, y))
        }
        (XVal::Lambda(_), _) | (_, XVal::Lambda(_)) => false,
        (XVal::Int(ia), XVal::Int(ib)) => ia == ib,
        _ => xval_to_bytes(a) == xval_to_bytes(b),
    }
}

pub fn xsh_getenv_req(name: &str) -> Result<XVal, String> {
    match env::var(name) {
        Ok(v) => Ok(xval_str(v.as_bytes())),
        Err(_) => Ok(xval_str(b"")),
    }
}

pub fn xsh_range_loop(start: i64, end: i64, step: i64) -> Result<XVal, String> {
    if step <= 0 && start <= end {
        return Err("range: step must be positive when start <= end".to_string());
    }
    if start > end {
        return Ok(xval_list(Vec::new()));
    }
    let count = ((end - start) / step + 1) as usize;
    let mut out = Vec::with_capacity(count);
    let mut cur = start;
    for _ in 0..count {
        out.push(XVal::Int(cur));
        cur += step;
    }
    Ok(xval_list(out))
}

pub fn xsh_reverse_val(v: &XVal) -> Result<XVal, String> {
    let xs = xval_to_list(v, "reverse")?;
    let mut out = Vec::with_capacity(xs.len());
    for el in xs.iter().rev() {
        out.push(el.clone());
    }
    Ok(xval_list(out))
}

fn xsh_split_bytes(text: &[u8], delim: &[u8]) -> XVal {
    if delim.is_empty() {
        let mut out = Vec::new();
        if let Ok(s) = std::str::from_utf8(text) {
            for ch in s.chars() {
                let mut buf = [0u8; 4];
                let enc = ch.encode_utf8(&mut buf);
                out.push(xval_str(enc.as_bytes()));
            }
        } else {
            for &b in text {
                out.push(xval_str(&[b]));
            }
        }
        return xval_list(out);
    }
    let mut out = Vec::new();
    let mut start = 0usize;
    let dlen = delim.len();
    let mut i = 0usize;
    while i + dlen <= text.len() {
        if &text[i..i + dlen] == delim {
            out.push(xval_str(&text[start..i]));
            i += dlen;
            start = i;
        } else {
            i += 1;
        }
    }
    out.push(xval_str(&text[start..]));
    xval_list(out)
}

fn xsh_flatten_args(args: &[XVal], out: &mut Vec<String>) {
    for v in args {
        match v {
            XVal::List(xs) => xsh_flatten_args(xs, out),
            _ => out.push(xval_to_string(v)),
        }
    }
}

pub fn xsh_exec_external(ctx: &mut XCtx, head: &XVal, args: &[XVal], mode: u8) -> Result<XVal, String> {
    let hstr = xval_to_string(head);
    let mut flat = Vec::new();
    xsh_flatten_args(args, &mut flat);
    if mode == 0 {
        // Capture mode -> {rc stdout stderr}
        let output = Command::new(&hstr)
            .args(&flat)
            .stdin(Stdio::null())
            .output()
            .map_err(|_| format!("could not find {} in PATH", hstr))?;
        let rc = output.status.code().unwrap_or(1) as i64;
        ctx.last_exit_code = rc;
        Ok(xval_list(vec![
            XVal::Int(rc),
            xval_str(&output.stdout),
            xval_str(&output.stderr),
        ]))
    } else {
        let _ = io::stdout().flush();
        let _ = io::stderr().flush();
        let status = Command::new(&hstr)
            .args(&flat)
            .status()
            .map_err(|_| format!("could not find {} in PATH", hstr))?;
        let rc = status.code().unwrap_or(1) as i64;
        ctx.last_exit_code = rc;
        Ok(XVal::Void)
    }
}

fn xsh_call_lambda(ctx: &mut XCtx, l: &XClosure, args: &[XVal]) -> Result<XVal, String> {
    if l.bare_ellipsis {
        return Err("varargs '...' needs a preceding parameter name to collect into, e.g. {first rest ...}".to_string());
    }
    if l.variadic {
        let fixed = l.arity - 1;
        if args.len() < fixed {
            return Err(format!("Mismatched args: expected at least {}, received {}", fixed, args.len()));
        }
        let mut bound = args[..fixed].to_vec();
        bound.push(xval_list(args[fixed..].to_vec()));
        return (l.func)(ctx, &l.caps, &bound);
    }
    if args.len() != l.arity {
        return Err(format!("Mismatched lambda args: expected {}, received {}", l.arity, args.len()));
    }
    (l.func)(ctx, &l.caps, args)
}

/// Calls a value: a lambda, or the name of a function, builtin or program.
pub fn xsh_call_value(ctx: &mut XCtx, callee: &XVal, args: &[XVal], mode: u8) -> Result<XVal, String> {
    if let XVal::Lambda(l) = callee {
        return xsh_call_lambda(ctx, l, args);
    }
    if matches!(callee, XVal::List(_) | XVal::Void) {
        return Err(format!("cannot call a value of type {}", xsh_typeof_str(callee)));
    }
    let name = xval_to_string(callee);
    if name.is_empty() { return Ok(XVal::Void); }
    if let Some(XVal::Lambda(l)) = ctx.funcs.get(name.as_str()).cloned() {
        return xsh_call_lambda(ctx, &l, args);
    }
    xsh_call_named_builtin(ctx, &name, args, mode)
}

fn xsh_expect_args(name: &str, args: &[XVal], want: usize) -> Result<(), String> {
    if args.len() == want { Ok(()) } else { Err(format!("Mismatched args to {}", name)) }
}

enum XFrame { Line, Record(Vec<u8>), Chunk(usize), Slurp, Read }

fn xsh_pipe_split(data: &[u8], frame: &XFrame) -> Vec<Vec<u8>> {
    let rune_end = |start: usize, size: usize| {
        let mut end = (start + size).min(data.len());
        while end < data.len() && end > start && data[end] & 0xC0 == 0x80 { end -= 1; }
        if end == start {
            end = (start + size).min(data.len());
            while end < data.len() && data[end] & 0xC0 == 0x80 { end += 1; }
        }
        end
    };
    match frame {
        XFrame::Slurp => vec![data.to_vec()],
        XFrame::Read | XFrame::Chunk(_) => {
            let size = if let XFrame::Chunk(n) = frame { *n } else { 4096 };
            let mut out = Vec::new();
            let mut start = 0;
            while start < data.len() {
                let end = rune_end(start, size);
                out.push(data[start..end].to_vec());
                start = end;
            }
            out
        }
        XFrame::Line | XFrame::Record(_) => {
            let delim: &[u8] = if let XFrame::Record(d) = frame { d } else { b"\n" };
            let mut out = Vec::new();
            let mut start = 0;
            let mut i = 0;
            while i + delim.len() <= data.len() {
                if &data[i..i + delim.len()] == delim {
                    out.push(data[start..i].to_vec());
                    i += delim.len();
                    start = i;
                } else {
                    i += 1;
                }
            }
            if start < data.len() { out.push(data[start..].to_vec()); }
            if matches!(frame, XFrame::Line) {
                for line in &mut out {
                    if line.last() == Some(&b'\r') { line.pop(); }
                }
            }
            out
        }
    }
}

fn xsh_pipe_lambda(ctx: &mut XCtx, l: &XClosure, frame: XFrame, input: Option<Vec<u8>>) -> Result<Vec<u8>, String> {
    let mut results = Vec::new();
    if l.arity == 0 && input.is_none() && matches!(frame, XFrame::Read) {
        results.push(xsh_call_lambda(ctx, l, &[])?);
    } else {
        if l.arity != 1 {
            return Err(format!("function stage expects 1 parameter, got {}", l.arity));
        }
        for piece in xsh_pipe_split(&input.unwrap_or_default(), &frame) {
            results.push(xsh_call_lambda(ctx, l, &[xval_str(&piece)])?);
        }
    }
    let mut out = Vec::new();
    for v in &results {
        if matches!(v, XVal::List(_) | XVal::Lambda(_)) {
            return Err(format!("function stage returned a {}, expected string", xsh_typeof_str(v)));
        }
        out.extend_from_slice(&xval_to_bytes(v));
    }
    Ok(out)
}

/// Runs one program stage with all of its input ready. `stream` leaves its output on this program's stdout.
fn xsh_pipe_program(ctx: &mut XCtx, words: &[XVal], input: Option<Vec<u8>>, stream: bool) -> Result<Vec<u8>, String> {
    let dispos = if words.len() > 1 { xval_to_bytes(&words[0]) } else { Vec::new() };
    let (merge, mute) = (dispos == b"merge", dispos == b"mute");
    let words = if merge || mute { &words[1..] } else { words };
    let head = xval_to_string(&words[0]);
    let mut flat = Vec::new();
    xsh_flatten_args(&words[1..], &mut flat);
    let mut cmd = Command::new(&head);
    cmd.args(&flat).stdin(Stdio::piped());
    let mut merged = None;
    if merge {
        let (reader, writer) = io::pipe().map_err(|e| e.to_string())?;
        cmd.stdout(writer.try_clone().map_err(|e| e.to_string())?).stderr(writer);
        merged = Some(reader);
    } else {
        if !stream { cmd.stdout(Stdio::piped()); }
        if mute { cmd.stderr(Stdio::null()); }
    }
    let mut child = cmd.spawn().map_err(|_| format!("external pipe stage could not find command \"{}\" in PATH", head))?;
    drop(cmd);
    let mut stdin = child.stdin.take();
    let feeder = std::thread::spawn(move || {
        if let (Some(pipe), Some(data)) = (stdin.as_mut(), input) { let _ = pipe.write_all(&data); }
    });
    let mut out = Vec::new();
    if let Some(mut reader) = merged {
        let _ = reader.read_to_end(&mut out);
    } else if let Some(mut reader) = child.stdout.take() {
        let _ = reader.read_to_end(&mut out);
    }
    let _ = feeder.join();
    let status = child.wait().map_err(|e| e.to_string())?;
    ctx.last_exit_code = status.code().unwrap_or(1) as i64;
    Ok(out)
}

/// Runs the stages of a pipe one after another; a lambda cannot move to another thread.
fn xsh_pipe_values(ctx: &mut XCtx, stages: &[XVal], capture: bool) -> Result<XVal, String> {
    if stages.is_empty() { return Err("pipe requires at least one stage".to_string()); }
    let _ = io::stdout().flush();
    let mut data: Option<Vec<u8>> = None;
    for (i, stage) in stages.iter().enumerate() {
        let single = [stage.clone()];
        let words: &[XVal] = if let XVal::List(xs) = stage { xs } else { &single };
        if words.is_empty() { return Err("pipe: a stage is empty".to_string()); }
        let mut lambda = None;
        let mut frame = XFrame::Read;
        if words.len() == 1 {
            lambda = match &words[0] {
                XVal::Lambda(l) => Some(Rc::clone(l)),
                other if !matches!(stage, XVal::List(_)) => match ctx.funcs.get(xval_to_string(other).as_str()) {
                    Some(XVal::Lambda(l)) => Some(Rc::clone(l)),
                    _ => None,
                },
                _ => None,
            };
        } else if let Some(XVal::Lambda(l)) = words.last() {
            let kind = xval_to_string(&words[0]);
            let sized = words.len() == 3;
            let found = match kind.as_str() {
                "each-line" if !sized => Some(XFrame::Line),
                "slurp" if !sized => Some(XFrame::Slurp),
                "each-record" if words.len() <= 3 => {
                    let delim = if sized { xval_to_bytes(&words[1]) } else { b"\n\n".to_vec() };
                    if delim.is_empty() { return Err("each-record: the delimiter must not be empty".to_string()); }
                    Some(XFrame::Record(delim))
                }
                "each-chunk" if words.len() <= 3 => {
                    let size = if sized { xval_to_int(&words[1], "each-chunk")? } else { 4096 };
                    if size <= 0 { return Err("each-chunk: the byte count must be positive".to_string()); }
                    Some(XFrame::Chunk(size as usize))
                }
                _ => None,
            };
            if let Some(f) = found {
                frame = f;
                lambda = Some(Rc::clone(l));
            }
        }
        let last = i + 1 == stages.len();
        let result = match lambda {
            Some(l) => {
                let out = xsh_pipe_lambda(ctx, &l, frame, data.take());
                if last { ctx.last_exit_code = 0; }
                out
            }
            None => xsh_pipe_program(ctx, words, data.take(), last && !capture),
        };
        data = Some(result.map_err(|e| format!("pipe stage {} failed: {}", i, e))?);
    }
    let out = data.unwrap_or_default();
    if capture { return Ok(xval_str(&out)); }
    let _ = io::stdout().write_all(&out);
    let _ = io::stdout().flush();
    Ok(XVal::Void)
}

pub fn xsh_call_named_builtin(ctx: &mut XCtx, name: &str, args: &[XVal], mode: u8) -> Result<XVal, String> {
    match name {
        "+" => {
            let mut acc = 0i64;
            for a in args { acc = acc.wrapping_add(xval_to_int(a, "+")?); }
            Ok(XVal::Int(acc))
        }
        "-" => {
            if args.is_empty() { return Err("Mismatched args to -".to_string()); }
            let mut acc = xval_to_int(&args[0], "-")?;
            if args.len() == 1 { return Ok(XVal::Int(-acc)); }
            for a in &args[1..] { acc = acc.wrapping_sub(xval_to_int(a, "-")?); }
            Ok(XVal::Int(acc))
        }
        "*" => {
            let mut acc = 1i64;
            for a in args { acc = acc.wrapping_mul(xval_to_int(a, "*")?); }
            Ok(XVal::Int(acc))
        }
        "/" => {
            if args.len() < 2 { return Err("Mismatched args to /".to_string()); }
            let a = xval_to_int(&args[0], "/")?;
            let b = xval_to_int(&args[1], "/")?;
            if b == 0 { return Err("division by zero".to_string()); }
            Ok(XVal::Int(a / b))
        }
        "+." => Ok(XVal::Float(xval_to_float(&args[0], "+.")? + xval_to_float(&args[1], "+.")?)),
        "-." => Ok(XVal::Float(xval_to_float(&args[0], "-.")? - xval_to_float(&args[1], "-.")?)),
        "*." => Ok(XVal::Float(xval_to_float(&args[0], "*.")? * xval_to_float(&args[1], "*.")?)),
        "/." => {
            let b = xval_to_float(&args[1], "/.")?;
            if b == 0.0 { return Err("division by zero".to_string()); }
            Ok(XVal::Float(xval_to_float(&args[0], "/.")? / b))
        }
        "gt" => Ok(XVal::Int(if xval_to_int(&args[0], "gt")? > xval_to_int(&args[1], "gt")? { 1 } else { 0 })),
        "lt" => Ok(XVal::Int(if xval_to_int(&args[0], "lt")? < xval_to_int(&args[1], "lt")? { 1 } else { 0 })),
        "gt." => Ok(XVal::Int(if xval_to_float(&args[0], "gt.")? > xval_to_float(&args[1], "gt.")? { 1 } else { 0 })),
        "lt." => Ok(XVal::Int(if xval_to_float(&args[0], "lt.")? < xval_to_float(&args[1], "lt.")? { 1 } else { 0 })),
        "eq" => Ok(XVal::Int(if args.len() >= 2 && xsh_eq_vals(&args[0], &args[1]) { 1 } else { 0 })),
        "nand" => {
            let a = xval_to_int(&args[0], "nand")? != 0;
            let b = xval_to_int(&args[1], "nand")? != 0;
            Ok(XVal::Int(if !(a && b) { 1 } else { 0 }))
        }
        "puts" | "put" => {
            let mut buf = Vec::new();
            for (i, a) in args.iter().enumerate() {
                if i > 0 { buf.push(b' '); }
                buf.extend_from_slice(&xval_to_bytes(a));
            }
            let _ = io::stdout().write_all(&buf);
            if name == "puts" { let _ = io::stdout().write_all(b"\n"); }
            let _ = io::stdout().flush();
            Ok(xval_str(&buf))
        }
        "format" => {
            let mut buf = Vec::new();
            for (i, a) in args.iter().enumerate() {
                if i > 0 { buf.push(b' '); }
                buf.extend_from_slice(&xval_to_bytes(a));
            }
            Ok(xval_str(&buf))
        }
        "dump" => Ok(xval_str(&xval_to_bytes(&args[0]))),
        "typeof" => Ok(xval_str(xsh_typeof_str(&args[0]).as_bytes())),
        "list" => Ok(xval_list(args.to_vec())),
        "cons" => {
            let xs = xval_to_list(&args[1], "cons")?;
            let mut out = Vec::with_capacity(xs.len() + 1);
            out.push(args[0].clone());
            out.extend_from_slice(&xs);
            Ok(xval_list(out))
        }
        "empty?" => {
            let e = match &args[0] {
                XVal::List(xs) => xs.is_empty(),
                XVal::Str(b) | XVal::Sym(b) => b.is_empty(),
                XVal::Void => true,
                _ => false,
            };
            Ok(XVal::Int(if e { 1 } else { 0 }))
        }
        "length" => {
            let n = match &args[0] {
                XVal::List(xs) => xs.len() as i64,
                XVal::Str(b) | XVal::Sym(b) => {
                    std::str::from_utf8(b).map(|s| s.chars().count()).unwrap_or(b.len()) as i64
                }
                v => {
                    let b = xval_to_bytes(v);
                    std::str::from_utf8(&b).map(|s| s.chars().count()).unwrap_or(b.len()) as i64
                }
            };
            Ok(XVal::Int(n))
        }
        "lindex" => {
            let xs = xval_to_list(&args[0], "lindex")?;
            let idx = xval_to_int(&args[1], "lindex index")?;
            if idx < 0 || (idx as usize) >= xs.len() {
                return Err(format!("lindex: index {} out of range for list of length {}", idx, xs.len()));
            }
            Ok(xs[idx as usize].clone())
        }
        "lset" => {
            let xs = xval_to_list(&args[0], "lset")?;
            let idx = xval_to_int(&args[1], "lset index")?;
            if idx < 0 || (idx as usize) >= xs.len() {
                return Err(format!("lset: index {} out of range for list of length {}", idx, xs.len()));
            }
            let mut out = xs.as_ref().clone();
            out[idx as usize] = args[2].clone();
            Ok(xval_list(out))
        }
        "lrange" => {
            let xs = xval_to_list(&args[0], "lrange")?;
            let llen = xs.len() as i64;
            let s_str = xval_to_string(&args[1]);
            let s = if s_str == "start" { 0 } else { xval_to_int(&args[1], "lrange start")? };
            let e_str = xval_to_string(&args[2]);
            let e = if e_str == "end" { llen } else { xval_to_int(&args[2], "lrange end")? };
            if s < 0 || e > llen || s > e {
                return Err(format!("lrange: bounds [{}:{}] out of range for list of length {}", s, e, llen));
            }
            Ok(xval_list(xs[(s as usize)..(e as usize)].to_vec()))
        }
        "split" => {
            let text = xval_to_bytes(&args[0]);
            let delim = xval_to_bytes(&args[1]);
            Ok(xsh_split_bytes(&text, &delim))
        }
        "join" => {
            let xs = xval_to_list(&args[0], "join")?;
            let delim = xval_to_bytes(&args[1]);
            let mut out = Vec::new();
            for (i, el) in xs.iter().enumerate() {
                if matches!(el, XVal::List(_)) {
                    return Err("join: every element must be a string; a nested list cannot be joined".to_string());
                }
                if i > 0 { out.extend_from_slice(&delim); }
                out.extend_from_slice(&xval_to_bytes(el));
            }
            Ok(xval_str(&out))
        }
        "chr" => {
            let cp = xval_to_int(&args[0], "chr")?;
            if cp >= 0 && cp <= 127 {
                Ok(xval_str(&[cp as u8]))
            } else if let Some(ch) = char::from_u32(cp as u32) {
                let mut buf = [0u8; 4];
                Ok(xval_str(ch.encode_utf8(&mut buf).as_bytes()))
            } else {
                Err(format!("chr: invalid code point {}", cp))
            }
        }
        "ord" => {
            let b = xval_to_bytes(&args[0]);
            Ok(XVal::Int(if b.is_empty() { 0 } else { b[0] as i64 }))
        }
        "substr" => {
            let b = xval_to_bytes(&args[0]);
            let mut st = xval_to_int(&args[1], "substr start")?;
            let mut ln = xval_to_int(&args[2], "substr len")?;
            if b.is_empty() || ln <= 0 { return Ok(xval_str(b"")); }
            if st < 0 { st = 0; }
            if (st as usize) >= b.len() { return Ok(xval_str(b"")); }
            let avail = (b.len() as i64) - st;
            if ln > avail { ln = avail; }
            Ok(xval_str(&b[(st as usize)..((st + ln) as usize)]))
        }
        "trimRight" => {
            let b = xval_to_bytes(&args[0]);
            let mut end = b.len();
            while end > 0 && matches!(b[end - 1], b' ' | b'\t' | b'\n' | b'\r') { end -= 1; }
            Ok(xval_str(&b[..end]))
        }
        "loadfile" => {
            let p = xval_to_string(&args[0]);
            let data = fs::read(&p).map_err(|e| format!("loadfile: {}: {}", p, e))?;
            Ok(xval_str(&data))
        }
        "writefile" => {
            let p = xval_to_string(&args[0]);
            let data = xval_to_bytes(&args[1]);
            fs::write(&p, &data).map_err(|e| format!("writefile: {}: {}", p, e))?;
            Ok(XVal::Void)
        }
        "file-exists?" => {
            let p = xval_to_string(&args[0]);
            Ok(XVal::Int(if Path::new(&p).exists() { 1 } else { 0 }))
        }
        "realpath" => {
            let p = xval_to_string(&args[0]);
            match fs::canonicalize(&p) {
                Ok(abs) => {
                    let abs_s = abs.to_string_lossy().into_owned();
                    let dir_s = abs.parent().map(|d| d.to_string_lossy().into_owned()).unwrap_or_else(|| ".".to_string());
                    Ok(xval_list(vec![XVal::Int(1), xval_str(abs_s.as_bytes()), xval_str(dir_s.as_bytes())]))
                }
                Err(_) => Ok(xval_list(vec![XVal::Int(0), xval_str(b""), xval_str(b"")])),
            }
        }
        "argv" => {
            let items: Vec<XVal> = ctx.args.iter().map(|s| xval_str(s.as_bytes())).collect();
            Ok(xval_list(items))
        }
        "getenv" => {
            let k = xval_to_string(&args[0]);
            Ok(xval_str(env::var(&k).unwrap_or_default().as_bytes()))
        }
        "set" => {
            let k = xval_to_string(&args[0]);
            if matches!(args[1], XVal::Lambda(_)) {
                return Err("set: value must be a string, got a lambda".to_string());
            }
            let v = xval_to_string(&args[1]);
            env::set_var(&k, &v);
            Ok(XVal::Void)
        }
        "cd" => {
            let target = if args.is_empty() {
                env::var("HOME").unwrap_or_else(|_| "/".to_string())
            } else {
                let raw = xval_to_string(&args[0]);
                if raw == "-" {
                    env::var("OLDPWD").map_err(|_| "cd: OLDPWD not set".to_string())?
                } else if raw == "~" || raw.starts_with("~/") {
                    let home = env::var("HOME").unwrap_or_default();
                    format!("{}{}", home, &raw[1..])
                } else {
                    raw
                }
            };
            let prev = env::current_dir().map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
            env::set_current_dir(&target).map_err(|e| format!("cd: {}: {}", target, e))?;
            env::set_var("OLDPWD", &prev);
            if let Ok(cur) = env::current_dir() { env::set_var("PWD", cur); }
            Ok(XVal::Void)
        }
        ".." => {
            let prev = env::current_dir().map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
            env::set_current_dir("..").map_err(|e| format!("cd: ..: {}", e))?;
            env::set_var("OLDPWD", &prev);
            Ok(XVal::Void)
        }
        "cwd" | "pwd" => {
            let cur = env::current_dir().map(|p| p.to_string_lossy().into_owned()).unwrap_or_default();
            Ok(xval_str(cur.as_bytes()))
        }
        "files" => {
            let d = if args.is_empty() { ".".to_string() } else { xval_to_string(&args[0]) };
            let mut out = Vec::new();
            if let Ok(rd) = fs::read_dir(&d) {
                for ent in rd.flatten() {
                    out.push(xval_str(ent.file_name().to_string_lossy().as_bytes()));
                }
            }
            Ok(xval_list(out))
        }
        "mkdir-p" => {
            if !args.is_empty() {
                let _ = fs::create_dir_all(xval_to_string(&args[0]));
            }
            Ok(XVal::Void)
        }
        "last-exit-code" => Ok(XVal::Int(ctx.last_exit_code)),
        "exit" => {
            let code = if args.is_empty() { 0 } else { xval_to_int(&args[0], "exit")? as i32 };
            std::process::exit(code);
        }
        "readline" => {
            let mut line = String::new();
            match io::stdin().read_line(&mut line) {
                Ok(0) => Ok(xval_list(vec![XVal::Int(0), xval_str(b"")])),
                Ok(_) => {
                    while line.ends_with('\n') || line.ends_with('\r') { line.pop(); }
                    Ok(xval_list(vec![XVal::Int(1), xval_str(line.as_bytes())]))
                }
                Err(_) => Ok(xval_list(vec![XVal::Int(0), xval_str(b"")])),
            }
        }
        "exec-cmd" => {
            let al = xval_to_list(&args[1], "exec-cmd")?;
            let cmode = if args.len() >= 3 && xval_to_int(&args[2], "exec-cmd")? != 0 { 0u8 } else { 1u8 };
            xsh_exec_external(ctx, &args[0], &al, cmode)
        }
        "try-exec-cmd" => {
            let al = xval_to_list(&args[1], "try-exec-cmd")?;
            let cmode = if args.len() >= 3 && xval_to_int(&args[2], "try-exec-cmd")? != 0 { 0u8 } else { 1u8 };
            match xsh_exec_external(ctx, &args[0], &al, cmode) {
                Ok(v) => Ok(xval_list(vec![XVal::Int(1), v])),
                Err(e) => {
                    ctx.last_exit_code = 127;
                    Ok(xval_list(vec![XVal::Int(0), xval_str(e.as_bytes())]))
                }
            }
        }
        "pipe-exec" => {
            let cap = args.len() >= 2 && xval_to_int(&args[1], "pipe-exec")? != 0;
            let out = xsh_pipe_values(ctx, &xval_to_list(&args[0], "pipe-exec")?, cap)?;
            if !cap { return Ok(out); }
            Ok(xval_list(vec![XVal::Int(ctx.last_exit_code), out, xval_str(b"")]))
        }
        "pipe" => xsh_pipe_values(ctx, args, mode == 0),
        "map" => {
            xsh_expect_args(name, args, 2)?;
            let xs = xval_to_list(&args[1], "map")?;
            let mut out = Vec::with_capacity(xs.len());
            for x in xs.iter() { out.push(xsh_call_value(ctx, &args[0], std::slice::from_ref(x), 0)?); }
            Ok(xval_list(out))
        }
        "filter" => {
            xsh_expect_args(name, args, 2)?;
            let xs = xval_to_list(&args[1], "filter")?;
            let mut out = Vec::new();
            for x in xs.iter() {
                let keep = xsh_call_value(ctx, &args[0], std::slice::from_ref(x), 0)?;
                if xval_to_int(&keep, "filter")? != 0 { out.push(x.clone()); }
            }
            Ok(xval_list(out))
        }
        "fold" => {
            xsh_expect_args(name, args, 3)?;
            let xs = xval_to_list(&args[2], "fold")?;
            let mut acc = args[1].clone();
            for x in xs.iter() { acc = xsh_call_value(ctx, &args[0], &[acc, x.clone()], 0)?; }
            Ok(acc)
        }
        "reverse" => {
            xsh_expect_args(name, args, 1)?;
            xsh_reverse_val(&args[0])
        }
        "range" => {
            xsh_expect_args(name, args, 3)?;
            xsh_range_loop(xval_to_int(&args[0], name)?, xval_to_int(&args[1], name)?, xval_to_int(&args[2], name)?)
        }
        "and" | "or" => {
            xsh_expect_args(name, args, 2)?;
            let (a, b) = (xval_to_int(&args[0], name)? != 0, xval_to_int(&args[1], name)? != 0);
            Ok(XVal::Int(if if name == "and" { a && b } else { a || b } { 1 } else { 0 }))
        }
        "not" => {
            xsh_expect_args(name, args, 1)?;
            Ok(XVal::Int(if xval_to_int(&args[0], name)? == 0 { 1 } else { 0 }))
        }
        "id" | "return" => args.first().cloned().ok_or_else(|| format!("{} expects at least 1 argument(s)", name)),
        "seq" => Ok(args.last().cloned().unwrap_or(XVal::Void)),
        _ => xsh_exec_external(ctx, &xval_str(name.as_bytes()), args, mode),
    }
}
