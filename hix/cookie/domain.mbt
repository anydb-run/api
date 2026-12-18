///|
priv enum DomainKind {
  HostOnly
  Fixed(String)
  Custom((StringView) -> String?)
}

///|
/// Domain selection policy for the `CookieI` device cookie.
///
/// Only validated multi-label DNS domains can construct a fixed domain via `CookieDomain::fixed`.
/// For ICANN Public Suffix List (`auto_tld` / PSL-checked `fixed`), use `anydb/api/hix/cookie/psl`.
pub struct CookieDomain {
  priv kind : DomainKind
}

///|
/// Omit the `Domain` attribute to bind the cookie strictly to the request host (default).
pub fn CookieDomain::host_only() -> CookieDomain {
  { kind: HostOnly, }
}

///|
/// Share the device cookie across a validated domain and its subdomains.
///
/// Raises `BadDomain` for an invalid DNS domain, IP literal, single-label name, or `localhost`.
pub fn CookieDomain::fixed(domain : String) -> CookieDomain raise CookieError {
  if !is_valid_cookie_domain(domain) {
    raise BadDomain
  }
  { kind: Fixed(ascii_to_lower(domain)), }
}

///|
/// Derive the cookie `Domain` dynamically from the request authority host via a custom resolver callback.
pub fn CookieDomain::custom(resolver : (StringView) -> String?) -> CookieDomain {
  { kind: Custom(resolver), }
}

///|
fn CookieDomain::resolve(
  self : CookieDomain,
  req : @srv.Request,
  trusted_forwarded_host~ : Bool = false,
) -> String? {
  match self.kind {
    HostOnly => None
    Fixed(d) => Some(d)
    Custom(resolver) =>
      match cookie_host(req, trusted_forwarded_host~) {
        Some(h) =>
          match resolver(h) {
            Some(dom) if !dom.is_empty() => Some(dom)
            _ => None
          }
        None => None
      }
  }
}
