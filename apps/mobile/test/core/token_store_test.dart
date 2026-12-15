import 'package:field_crm/core/storage/token_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('TokenPair never prints its token values', () {
    const t = TokenPair(accessToken: 'AAA-secret', refreshToken: 'RRR-secret');
    expect(t.toString(), isNot(contains('secret')));
    expect('$t', 'TokenPair(<redacted>)');
  });

  test('InMemoryTokenStore writes, reads and clears', () async {
    final store = InMemoryTokenStore();
    expect(await store.read(), isNull);
    await store.write(const TokenPair(accessToken: 'a', refreshToken: 'r'));
    final read = await store.read();
    expect(read?.accessToken, 'a');
    expect(read?.refreshToken, 'r');
    await store.clear();
    expect(await store.read(), isNull);
  });
}
