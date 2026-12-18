///|
/// Public suffix matched against the ICANN Public Suffix List.
#derive(Eq, Debug)
pub struct Suffix {
  value : String
  is_icann : Bool
  is_fqdn : Bool
}

///|
/// Return the matched public suffix string (preserving input case).
pub fn Suffix::to_string(self : Suffix) -> String {
  self.value
}

///|
/// Return `true` if the suffix matched an explicit ICANN rule (`false` for implicit `*`).
pub fn Suffix::is_icann(self : Suffix) -> Bool {
  self.is_icann
}

///|
/// Return `true` if the input was an FQDN with a trailing dot.
pub fn Suffix::is_fqdn(self : Suffix) -> Bool {
  self.is_fqdn
}

///|
/// Registrable domain (one label plus public suffix).
#derive(Eq, Debug)
pub struct Domain {
  value : String
  suffix : Suffix
}

///|
/// Return the registrable domain string (preserving input case).
pub fn Domain::to_string(self : Domain) -> String {
  self.value
}

///|
/// Return the public suffix portion of this registrable domain.
pub fn Domain::suffix(self : Domain) -> Suffix {
  self.suffix
}

///|
/// Zero-copy byte-view public suffix match.
#derive(Eq, Debug)
pub struct SuffixBytes {
  value : BytesView
  is_icann : Bool
  is_fqdn : Bool
}

///|
/// Return the matched public suffix bytes slice.
pub fn SuffixBytes::view(self : SuffixBytes) -> BytesView {
  self.value
}

///|
/// Return `true` if the suffix matched an explicit ICANN rule (`false` for implicit `*`).
pub fn SuffixBytes::is_icann(self : SuffixBytes) -> Bool {
  self.is_icann
}

///|
/// Return `true` if the input was an FQDN with a trailing dot.
pub fn SuffixBytes::is_fqdn(self : SuffixBytes) -> Bool {
  self.is_fqdn
}

///|
/// Zero-copy byte-view registrable domain match.
#derive(Eq, Debug)
pub struct DomainBytes {
  value : BytesView
  suffix : SuffixBytes
}

///|
/// Return the registrable domain bytes slice.
pub fn DomainBytes::view(self : DomainBytes) -> BytesView {
  self.value
}

///|
/// Return the public suffix portion of this registrable domain.
pub fn DomainBytes::suffix(self : DomainBytes) -> SuffixBytes {
  self.suffix
}

///|
/// Static flat-packed reverse-label Trie table for ICANN Public Suffix lookup.
pub struct PslTable {
  priv labels : Bytes
  priv nodes : FixedArray[Bytes]
  priv root_bucket : Bytes
}
