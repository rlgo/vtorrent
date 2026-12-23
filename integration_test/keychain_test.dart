import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:vtorrent3/data/local_store.dart';
import 'package:vtorrent3/models/profile.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('macOS Keychain stores and deletes profile credentials', (tester) async {
    final store = KeychainSecretStore();
    const id = 'integration-test-profile-do-not-use';
    await store.write(id, const SecretBundle(password: 'correct horse battery staple', apiKey: 'vt_demo_key'));
    final loaded = await store.read(id);
    expect(loaded.password, 'correct horse battery staple');
    expect(loaded.apiKey, 'vt_demo_key');

    await store.write(id, const SecretBundle(password: 'updated password', apiKey: ''));
    final updated = await store.read(id);
    expect(updated.password, 'updated password');
    expect(updated.apiKey, '');

    await store.delete(id);
    final cleared = await store.read(id);
    expect(cleared.password, '');
    expect(cleared.apiKey, '');
  });
}
