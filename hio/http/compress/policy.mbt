///|
fn starts_with_ignore_ascii_case(hay : StringView, prefix : StringView) -> Bool {
  if hay.length() < prefix.length() {
    return false
  }
  @base.ascii_eq_ignore_case(hay[0:prefix.length()], prefix)
}

///|
fn contains_token(
  value : StringView,
  token : StringView,
  wildcard~ : Bool = false,
) -> Bool {
  let mut start = 0
  while start < value.length() {
    let end = field_end(value, start, ',')
    let item = trim_ows(value[start:end])
    if (wildcard && item == "*") || @base.ascii_eq_ignore_case(item, token) {
      return true
    }
    start = end + 1
  }
  false
}

///|
fn is_incompressible_mime(val : StringView) -> Bool {
  let mime = trim_ows(val[:field_end(val, 0, ';')])
  if @base.ascii_eq_ignore_case(mime, "image/svg+xml") {
    return false
  }
  starts_with_ignore_ascii_case(mime, "image/") ||
  starts_with_ignore_ascii_case(mime, "audio/") ||
  starts_with_ignore_ascii_case(mime, "video/") ||
  starts_with_ignore_ascii_case(mime, "font/") ||
  @base.ascii_eq_ignore_case(mime, "application/zip") ||
  @base.ascii_eq_ignore_case(mime, "application/gzip") ||
  @base.ascii_eq_ignore_case(mime, "application/x-gzip") ||
  @base.ascii_eq_ignore_case(mime, "application/zstd") ||
  @base.ascii_eq_ignore_case(mime, "application/pdf")
}

///|
/// Returns `true` when RFC 9110 rules allow compressing this response head.
pub fn is_head_eligible(
  meth : @base.Method,
  status : Int32,
  headers : @base.Headers,
) -> Bool {
  !(meth is Head) && classify(meth, status, headers) is Negotiable
}

///|
priv enum Eligibility {
  Unmanaged
  IdentityOnly
  Negotiable
}

///|
/// Existing content codings belong to the application. Other exclusions
/// can still require a 406 when the client disallows identity.
fn classify(
  meth : @base.Method,
  status : Int32,
  headers : @base.Headers,
) -> Eligibility {
  if @base.is_bodyless_status(status) ||
    (meth is Other("CONNECT") && status >= 200 && status < 300) {
    return Unmanaged
  }
  let mut excluded = status == 206
  let mut mime : String? = None
  for (name, value) in headers.entries() {
    if @base.ascii_eq_ignore_case(name, "content-encoding") {
      return Unmanaged
    }
    if excluded {
      continue
    }
    if @base.ascii_eq_ignore_case(name, "content-type") && mime is None {
      mime = Some(value)
    } else if @base.ascii_eq_ignore_case(name, "content-range") ||
      @base.ascii_eq_ignore_case(name, "content-digest") ||
      @base.ascii_eq_ignore_case(name, "repr-digest") ||
      (
        @base.ascii_eq_ignore_case(name, "cache-control") &&
        contains_token(value, "no-transform")
      ) {
      excluded = true
    }
  }
  if excluded || (mime is Some(value) && is_incompressible_mime(value)) {
    IdentityOnly
  } else {
    Negotiable
  }
}

///|
/// Ensures `Vary` includes `accept-encoding` idempotently while preserving all existing `Vary` headers.
pub fn ensure_vary_accept_encoding(headers : @base.Headers) -> Unit {
  let mut first : String? = None
  let mut multiple = false
  for (name, value) in headers.entries() {
    if !@base.ascii_eq_ignore_case(name, "vary") {
      continue
    }
    if contains_token(value, "accept-encoding", wildcard=true) {
      return
    }
    if first is None {
      first = Some(value)
    } else {
      multiple = true
    }
  }
  if !multiple && first is Some(value) {
    headers.set("Vary", "\{value}, Accept-Encoding")
  } else {
    headers.append("Vary", "Accept-Encoding")
  }
}

///|
/// Weakens a strong `ETag` (`"abc"` -> `W/"abc"`) per RFC 9110 §8.8.3.
pub fn weaken_strong_etag(headers : @base.Headers) -> Unit {
  match headers.get("etag") {
    Some(val) => {
      let trimmed = trim_ows(val)
      if trimmed.has_prefix("\"") {
        headers.set("ETag", "W/\{trimmed}")
      }
    }
    None => ()
  }
}
