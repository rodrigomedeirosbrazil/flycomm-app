final _tagPattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})\.(\d{1,2})$');

/// Converte a tag `AAAA-MM-DD.N` do release em `versionCode` `AAAAMMDDNN`,
/// a mesma regra do `release.yml`. `null` se a tag não bater o formato ou se
/// N passar de 99.
int? versionCodeFromTag(String tag) {
  final m = _tagPattern.firstMatch(tag);
  if (m == null) return null;
  final n = int.parse(m.group(4)!);
  if (n > 99) return null;
  final day = int.parse('${m.group(1)}${m.group(2)}${m.group(3)}');
  return day * 100 + n;
}
