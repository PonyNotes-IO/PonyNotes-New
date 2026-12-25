import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/copy_and_paste/clipboard_service.dart';
import 'package:appflowy/plugins/shared/share/publish_tab.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../../shared/constants.dart';
import '../../../shared/util.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('publish, update and republish keep the same public address',
      (tester) async {
    await tester.initializeAppFlowy(
      cloudType: AuthenticatorType.appflowyCloudSelfHost,
    );
    await tester.tapGoogleLoginInButton();
    await tester.expectToSeeHomePageWithGetStartedPage();
    await tester.createNewPageInSpace(
      spaceName: Constants.generalSpaceName,
      layout: ViewLayoutPB.Document,
      pageName: 'Document',
    );
    await tester.editor.tapLineOfEditorAt(0);
    await tester.ime.insertText('Document to publish');
    await tester.openPublishMenu();

    final publish = find.byType(PublishButton);
    final withdraw = find.byType(UnPublishButton);
    final copy = find.byTooltip(LocaleKeys.shareAction_copyLink.tr());
    Future<String> submitAndCopy() async {
      await tester.tapButton(publish);
      await tester.pumpUntilFound(copy);
      expect(withdraw, findsOneWidget);
      await tester.tapButton(copy);
      return (await getIt<ClipboardService>().getData()).plainText!;
    }

    final address = await submitAndCopy();
    expect(Uri.parse(address).path, matches(r'^/s/[^/]+/[^/]+$'));
    expect(await submitAndCopy(), address);
    await tester.tapButton(withdraw);
    await tester.pumpUntilNotFound(withdraw);
    expect(copy, findsNothing);
    expect(await submitAndCopy(), address);
  });
}
