///|
fn registrable_host(host : StringView) -> String? {
  if !@cookie.is_valid_cookie_domain(host) {
    return None
  }
  match @public_suffix.domain_view(host) {
    Some(dom) => {
      let lower = @cookie.ascii_to_lower(dom)
      if lower == "localhost" || lower.has_suffix(".localhost") {
        None
      } else {
        Some(lower)
      }
    }
    None => None
  }
}

///|
/// Extract the registrable domain from a host or authority string (`api.example.com.cn:8443` -> `example.com.cn`).
/// Uses the compiled ICANN Public Suffix List (`anydb/api/psl`).
/// Returns `None` for IP addresses, `localhost`, malformed authorities, or bare public suffixes.
pub fn registrable_domain(raw_host : StringView) -> String? {
  match @cookie.parse_authority_host(raw_host) {
    Some(host) => registrable_host(host)
    None => None
  }
}

///|
/// Share the device cookie across the ICANN registrable domain (eTLD+1) of the request authority
/// (or a single trusted `X-Forwarded-Host`).
pub fn auto_tld() -> @cookie.CookieDomain {
  @cookie.CookieDomain::custom(registrable_host)
}

///|
/// Share the device cookie across a fixed domain after full ICANN Public Suffix List validation
/// (rejecting bare public suffixes such as `"co.uk"` or `"com.cn"`).
pub fn fixed(domain : String) -> @cookie.CookieDomain raise @cookie.CookieError {
  if registrable_host(domain) is None {
    raise BadDomain
  }
  @cookie.CookieDomain::fixed(domain)
}
