// xsh_rt.rs — Zero-dependency Rust std runtime for xshc (-rs / -emit-rs backend)
#![allow(unused_variables, unused_mut, unused_assignments, dead_code, non_snake_case, unreachable_code)]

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
    /// Key/value pairs sorted by key bytes; keys are Str or Sym.
    Dict(Rc<Vec<(XVal, XVal)>>),
}

pub struct XCtx {
    pub last_exit_code: i64,
    pub args: Vec<String>,
    pub script_dir: String,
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
        }
    }
}

pub fn xval_void() -> XVal { XVal::Void }
pub fn xval_int(i: i64) -> XVal { XVal::Int(i) }
pub fn xval_float(f: f64) -> XVal { XVal::Float(f) }
pub fn xval_str(s: &[u8]) -> XVal { XVal::Str(Rc::from(s)) }
pub fn xval_sym(s: &[u8]) -> XVal { XVal::Sym(Rc::from(s)) }
pub fn xval_list(xs: Vec<XVal>) -> XVal { XVal::List(Rc::new(xs)) }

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
        XVal::Dict(ps) => {
            let mut out = b"{dict".to_vec();
            for (k, v) in ps.iter() {
                out.push(b' ');
                out.extend_from_slice(&xval_to_bytes(k));
                out.push(b' ');
                out.extend_from_slice(&xval_to_bytes(v));
            }
            out.push(b'}');
            out
        }
    }
}

/// Byte index of the first occurrence of sub in s at or after start, or -1.
fn xsh_find_bytes(s: &[u8], sub: &[u8], start: usize) -> i64 {
    if start > s.len() { return -1; }
    if sub.is_empty() { return start as i64; }
    s[start..].windows(sub.len()).position(|w| w == sub).map(|p| (p + start) as i64).unwrap_or(-1)
}

fn xsh_dict_key(k: &XVal, op: &str) -> Result<XVal, String> {
    match k {
        XVal::Str(_) | XVal::Sym(_) => Ok(k.clone()),
        XVal::Int(i) => Ok(xval_sym(i.to_string().as_bytes())),
        XVal::Float(_) => Ok(xval_str(&xval_to_bytes(k))),
        _ => Err(format!("{}: key must be a string, got {}", op, xsh_typeof_str(k))),
    }
}

fn xval_to_dict(v: &XVal, op: &str) -> Result<Rc<Vec<(XVal, XVal)>>, String> {
    match v {
        XVal::Dict(ps) => Ok(Rc::clone(ps)),
        _ => Err(format!("{}: expected a dict, got {}", op, xsh_typeof_str(v))),
    }
}

/// Ok(index) when the key is present, Err(insertion index) otherwise.
fn xsh_dict_find(ps: &[(XVal, XVal)], key: &XVal) -> Result<usize, usize> {
    let kb = xval_to_bytes(key);
    ps.binary_search_by(|(k, _)| xval_to_bytes(k).cmp(&kb))
}

fn xsh_dict_set(d: &XVal, k: &XVal, v: &XVal, op: &str) -> Result<XVal, String> {
    let ps = xval_to_dict(d, op)?;
    let key = xsh_dict_key(k, op)?;
    let mut out = ps.as_ref().clone();
    match xsh_dict_find(&out, &key) {
        Ok(i) => out[i] = (key, v.clone()),
        Err(i) => out.insert(i, (key, v.clone())),
    }
    Ok(XVal::Dict(Rc::new(out)))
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
        XVal::Dict(_) => "dict",
    }
}

pub fn xsh_eq_vals(a: &XVal, b: &XVal) -> bool {
    match (a, b) {
        (XVal::Dict(da), XVal::Dict(db)) => {
            da.len() == db.len()
                && da.iter().zip(db.iter()).all(|((ka, va), (kb, vb))| xsh_eq_vals(ka, kb) && xsh_eq_vals(va, vb))
        }
        (XVal::Dict(_), _) | (_, XVal::Dict(_)) => false,
        (XVal::List(la), XVal::List(lb)) => {
            la.len() == lb.len() && la.iter().zip(lb.iter()).all(|(x, y)| xsh_eq_vals(x, y))
        }
        (XVal::List(_), _) | (_, XVal::List(_)) => false,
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

fn xsh_pipe_exec(ctx: &mut XCtx, stages: &XVal, capture: bool) -> Result<XVal, String> {
    let stgs = xval_to_list(stages, "pipe-exec")?;
    if stgs.is_empty() { return Ok(XVal::Void); }
    if stgs.len() == 1 {
        let cmd = xval_to_list(&stgs[0], "pipe")?;
        if cmd.is_empty() { return Ok(XVal::Void); }
        return xsh_exec_external(ctx, &cmd[0], &cmd[1..], if capture { 0 } else { 1 });
    }
    let _ = io::stdout().flush();
    let _ = io::stderr().flush();
    let mut prev_out: Option<Stdio> = None;
    let mut children = Vec::with_capacity(stgs.len());
    let n = stgs.len();
    for (i, stg) in stgs.iter().enumerate() {
        let cmd = xval_to_list(stg, "pipe")?;
        if cmd.is_empty() { continue; }
        let hstr = xval_to_string(&cmd[0]);
        let mut flat = Vec::new();
        xsh_flatten_args(&cmd[1..], &mut flat);
        let mut c = Command::new(&hstr);
        c.args(&flat);
        if let Some(p) = prev_out.take() { c.stdin(p); }
        if i + 1 < n || capture {
            c.stdout(Stdio::piped());
        } else {
            c.stdout(Stdio::inherit());
        }
        let mut child = c.spawn().map_err(|_| format!("pipe: could not find {} in PATH", hstr))?;
        if i + 1 < n {
            if let Some(out) = child.stdout.take() {
                prev_out = Some(Stdio::from(out));
            }
        }
        children.push(child);
    }
    let mut out_bytes = Vec::new();
    if capture {
        if let Some(last) = children.last_mut() {
            if let Some(mut out) = last.stdout.take() {
                let _ = out.read_to_end(&mut out_bytes);
            }
        }
    }
    let mut last_rc = 0i64;
    for (i, mut ch) in children.into_iter().enumerate() {
        if let Ok(st) = ch.wait() {
            if i + 1 == n { last_rc = st.code().unwrap_or(1) as i64; }
        }
    }
    ctx.last_exit_code = last_rc;
    if capture {
        Ok(xval_list(vec![XVal::Int(last_rc), xval_str(&out_bytes), xval_str(b"")]))
    } else {
        Ok(XVal::Void)
    }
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
                XVal::Dict(ps) => ps.is_empty(),
                XVal::Str(b) | XVal::Sym(b) => b.is_empty(),
                XVal::Void => true,
                _ => false,
            };
            Ok(XVal::Int(if e { 1 } else { 0 }))
        }
        "length" => {
            let n = match &args[0] {
                XVal::List(xs) => xs.len() as i64,
                XVal::Dict(ps) => ps.len() as i64,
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
        "dict" => {
            if args.len() % 2 != 0 {
                return Err("dict: expected key value pairs, got an odd number of arguments".to_string());
            }
            let mut d = XVal::Dict(Rc::new(Vec::new()));
            for pair in args.chunks(2) {
                let key = xsh_dict_key(&pair[0], "dict")?;
                if xsh_dict_find(&xval_to_dict(&d, "dict")?, &key).is_ok() {
                    return Err(format!("dict: key \"{}\" given twice", xval_to_string(&key)));
                }
                d = xsh_dict_set(&d, &key, &pair[1], "dict")?;
            }
            Ok(d)
        }
        "dict-get" => {
            if args.len() != 2 && args.len() != 3 {
                return Err("Mismatched args to dict-get".to_string());
            }
            let ps = xval_to_dict(&args[0], "dict-get")?;
            let key = xsh_dict_key(&args[1], "dict-get")?;
            match xsh_dict_find(&ps, &key) {
                Ok(i) => Ok(ps[i].1.clone()),
                Err(_) if args.len() == 3 => Ok(args[2].clone()),
                Err(_) => Err(format!("dict-get: key \"{}\" not found", xval_to_string(&key))),
            }
        }
        "dict-set" => xsh_dict_set(&args[0], &args[1], &args[2], "dict-set"),
        "dict-has?" => {
            let ps = xval_to_dict(&args[0], "dict-has?")?;
            let key = xsh_dict_key(&args[1], "dict-has?")?;
            Ok(XVal::Int(if xsh_dict_find(&ps, &key).is_ok() { 1 } else { 0 }))
        }
        "dict-del" => {
            let ps = xval_to_dict(&args[0], "dict-del")?;
            let key = xsh_dict_key(&args[1], "dict-del")?;
            match xsh_dict_find(&ps, &key) {
                Ok(i) => {
                    let mut out = ps.as_ref().clone();
                    out.remove(i);
                    Ok(XVal::Dict(Rc::new(out)))
                }
                Err(_) => Ok(args[0].clone()),
            }
        }
        "dict-keys" => Ok(xval_list(xval_to_dict(&args[0], "dict-keys")?.iter().map(|(k, _)| k.clone()).collect())),
        "dict-values" => Ok(xval_list(xval_to_dict(&args[0], "dict-values")?.iter().map(|(_, v)| v.clone()).collect())),
        "dict-pairs" => Ok(xval_list(
            xval_to_dict(&args[0], "dict-pairs")?
                .iter()
                .map(|(k, v)| xval_list(vec![k.clone(), v.clone()]))
                .collect(),
        )),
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
        "string-find" => {
            if args.len() != 2 && args.len() != 3 {
                return Err("Mismatched args to string-find".to_string());
            }
            let s = xval_to_bytes(&args[0]);
            let sub = xval_to_bytes(&args[1]);
            let st = if args.len() == 3 { xval_to_int(&args[2], "string-find start")?.max(0) as usize } else { 0 };
            Ok(XVal::Int(xsh_find_bytes(&s, &sub, st)))
        }
        "string-replace" => {
            let s = xval_to_bytes(&args[0]);
            let old = xval_to_bytes(&args[1]);
            let repl = xval_to_bytes(&args[2]);
            if old.is_empty() {
                return Err("string-replace: the text to replace must not be empty".to_string());
            }
            let mut out = Vec::with_capacity(s.len());
            let mut i = 0usize;
            while i < s.len() {
                let at = xsh_find_bytes(&s, &old, i);
                if at < 0 {
                    out.extend_from_slice(&s[i..]);
                    break;
                }
                let at = at as usize;
                out.extend_from_slice(&s[i..at]);
                out.extend_from_slice(&repl);
                i = at + old.len();
            }
            Ok(xval_str(&out))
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
            if matches!(args[1], XVal::Dict(_)) {
                return Err("set: value must be a string, got a dict. Variables are environment variables; keep the dict in a `with` binding.".to_string());
            }
            let k = xval_to_string(&args[0]);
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
            xsh_pipe_exec(ctx, &args[0], cap)
        }
        _ => xsh_exec_external(ctx, &xval_str(name.as_bytes()), args, mode),
    }
}
