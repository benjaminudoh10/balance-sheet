import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:balance_sheet/controllers/app_controller.dart';
import 'package:balance_sheet/controllers/security_controller.dart';
import 'package:balance_sheet/main.dart';
import 'package:balance_sheet/screens/lock_screen.dart';
import 'package:balance_sheet/security/pin_hash.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:google_fonts/google_fonts.dart';

// These tests exercise the real app lifecycle and navigation without starting
// database cleanup or fetching package metadata.
class _TestAppController extends AppController {
  @override
  // Intentionally skip the database and platform side effects in AppController.
  // ignore: must_call_super
  void onInit() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory storageDirectory;
  late SecurityController security;
  late bool biometricResult;
  int biometricCalls = 0;

  setUpAll(() async {
    storageDirectory = await Directory.systemTemp.createTemp('app_resume_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => storageDirectory.path,
    );
    await GetStorage.init();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() async {
    await GetStorage().erase();
    await PinHash.persistPin(GetStorage(), '1234');
    Get.put<AppController>(_TestAppController(), permanent: true);
    security = Get.put(SecurityController(), permanent: true);
    security.reloadFromStorage();
    security.markSessionUnlocked();
    biometricResult = true;
    biometricCalls = 0;

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/local_auth'),
      (call) async {
        if (call.method == 'getAvailableBiometrics') return ['fingerprint'];
        if (call.method == 'authenticate') {
          biometricCalls++;
          return biometricResult;
        }
        return false;
      },
    );

    // Supply test font assets so the actual app theme needs no network or cache.
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final asset = utf8.decode(message!.buffer.asUint8List());
      if (asset == 'AssetManifest.bin') {
        return const StandardMessageCodec().encodeMessage({
          for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold'])
            'fonts/Inter-$weight.ttf': [
              {'asset': 'fonts/Inter-$weight.ttf'},
            ],
        });
      }
      if (asset.startsWith('fonts/Inter-')) return ByteData(0);
      return null;
    });
  });

  tearDown(Get.reset);

  tearDownAll(() async {
    GoogleFonts.config.allowRuntimeFetching = true;
    await storageDirectory.delete(recursive: true);
  });

  Future<TextEditingController> openDraft(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const MyApp());
    // Replace splash before its timer fires, without building the data screens.
    Get.offAll(
      () => const Scaffold(body: Text('Transactions')),
      transition: Transition.noTransition,
    );
    await tester.pumpAndSettle();
    final draft = TextEditingController();
    addTearDown(draft.dispose);
    Get.to(
      () => Scaffold(
        appBar: AppBar(title: const Text('Investment draft')),
        body: TextField(controller: draft),
      ),
      routeName: '/investment-draft',
      transition: Transition.noTransition,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Unsaved investment');
    return draft;
  }

  Future<void> backgroundAndResume(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // The PIN field's cursor animates continuously while focused.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  Future<void> enterPin(WidgetTester tester, String value) async {
    await tester.enterText(find.byType(EditableText), value);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> finish(WidgetTester tester) async {
    // Let any failed-attempt snackbar finish its display and exit animation.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('PIN unlock restores the screen, draft, and navigation stack',
      (tester) async {
    final draft = await openDraft(tester);
    final originalScreen = tester.element(find.text('Investment draft'));

    // Repeat to catch accumulated lock routes from hidden/paused notifications.
    for (var cycle = 0; cycle < 2; cycle++) {
      await backgroundAndResume(tester);
      expect(find.byType(LockScreen), findsOneWidget);
      expect(find.text('Investment draft'), findsNothing);
      expect(security.sessionUnlocked.value, isFalse);
      expect(find.byType(BackButton), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(LockScreen), findsOneWidget);

      await enterPin(tester, '1234');
      expect(find.byType(LockScreen), findsNothing);
      expect(
          tester.element(find.text('Investment draft')), same(originalScreen));
      expect(draft.text, 'Unsaved investment');
      expect(security.sessionUnlocked.value, isTrue);
    }

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Transactions'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('invalid PIN keeps the route locked and permits retry',
      (tester) async {
    await openDraft(tester);
    await backgroundAndResume(tester);
    final lock = tester.element(find.byType(LockScreen));
    await enterPin(tester, '0000');

    expect(tester.element(find.byType(LockScreen)), same(lock));
    expect(security.sessionUnlocked.value, isFalse);
    expect(find.text('Investment draft'), findsNothing);
    expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        isEmpty);

    // Retry while the error snackbar is still open.
    await enterPin(tester, '1234');
    expect(find.byType(LockScreen), findsNothing);
    expect(find.text('Unsaved investment'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('biometric unlock restores the previous screen', (tester) async {
    await openDraft(tester);
    security.biometricsInUse.value = true;
    await backgroundAndResume(tester);
    await tester.pumpAndSettle();

    expect(biometricCalls, 1);
    expect(find.byType(LockScreen), findsNothing);
    expect(find.text('Unsaved investment'), findsOneWidget);
    expect(security.sessionUnlocked.value, isTrue);
    await finish(tester);
  });

  testWidgets('cancelled biometrics stays locked with PIN fallback',
      (tester) async {
    await openDraft(tester);
    security.biometricsInUse.value = true;
    biometricResult = false;
    await backgroundAndResume(tester);

    expect(biometricCalls, 1);
    expect(find.byType(LockScreen), findsOneWidget);
    expect(security.sessionUnlocked.value, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Investment draft'), findsNothing);

    await enterPin(tester, '1234');
    expect(find.text('Unsaved investment'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('backgrounding during a system sub-flow preserves the screen',
      (tester) async {
    await openDraft(tester);
    final gate = Completer<void>();
    final subFlow = security.runWithSubFlow(() => gate.future);
    await backgroundAndResume(tester);

    expect(find.byType(LockScreen), findsNothing);
    expect(find.text('Unsaved investment'), findsOneWidget);
    gate.complete();
    await subFlow;

    await backgroundAndResume(tester);
    expect(find.byType(LockScreen), findsOneWidget);
    await enterPin(tester, '1234');
    await finish(tester);
  });

  testWidgets('without a PIN, resuming leaves the screen intact',
      (tester) async {
    await openDraft(tester);
    security.pinIsSet.value = false;
    await backgroundAndResume(tester);

    expect(find.byType(LockScreen), findsNothing);
    expect(find.text('Unsaved investment'), findsOneWidget);
    await finish(tester);
  });
}
