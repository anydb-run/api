#ifndef ANYDB_X509_VALIDITY_H
#define ANYDB_X509_VALIDITY_H
#include "../encoding.h"

// Gregorian calendar, independent of local time zones and time_t width.
static int days_before_year(int year) {
  int y = year - 1;
  return y * 365 + y / 4 - y / 100 + y / 400;
}
static int pair(const u8 *p) { return (p[0] - '0') * 10 + p[1] - '0'; }
static int cert_time(View *v, int64_t *seconds) {
  if (!v->n || (*v->p != 23 && *v->p != 24))
    return 0;
  int tag = *v->p;
  View t = der(v, tag);
  if (t.n != (tag == 23 ? 13 : 15) || t.p[t.n - 1] != 'Z')
    return 0;
  for (size_t i = 0; i < t.n - 1; i++)
    if (t.p[i] < '0' || t.p[i] > '9')
      return 0;
  // RFC 5280 section 4.1.2.5. UTCTime spans 1950 through 2049.
  const u8 *p = t.p + t.n - 13;
  int yy = pair(p);
  int year = (tag == 24 ? pair(t.p) * 100 : yy < 50 ? 2000 : 1900) + yy;
  int month = pair(p + 2), day = pair(p + 4);
  int hour = pair(p + 6), minute = pair(p + 8), second = pair(p + 10);
  if (!year || !month || month > 12 || !day || hour > 23 || minute > 59 || second > 59)
    return 0;
  static const int start[] = {0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365};
  int leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
  if (day > start[month] - start[month - 1] + (month == 2 && leap))
    return 0;
  int64_t days = days_before_year(year) - days_before_year(1970) + start[month - 1] +
                 (month > 2 && leap) + day - 1;
  *seconds = days * 86400 + hour * 3600 + minute * 60 + second;
  return 1;
}
static int validity(View v, int64_t *not_before, int64_t *not_after) {
  return cert_time(&v, not_before) && cert_time(&v, not_after) && done(v) &&
         *not_before <= *not_after;
}
#endif
