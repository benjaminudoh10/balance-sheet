import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/controllers/security_controller.dart';
import 'package:balance_sheet/widgets/inputs.dart';
import 'package:balance_sheet/widgets/midnight_grid_painter.dart';
import 'package:balance_sheet/widgets/pin_field_card.dart';
import 'package:balance_sheet/utils/app_haptics.dart';
import 'package:balance_sheet/widgets/pin_hero_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:get/get.dart';

/// PIN entry when unlocking the app, or when confirming removal of the access PIN from Settings.
class LockScreen extends StatefulWidget {
  const LockScreen({super.key, this.resumePreviousRoute = false});

  /// Background locking covers the existing navigation stack until authentication.
  final bool resumePreviousRoute;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> with WidgetsBindingObserver {
  final SecurityController _securityController = Get.find();

  late final TextEditingController _pinController;
  late final FocusNode _pinFocus;

  /// One automatic biometric (or PIN focus when biometrics off) per [LockScreen] instance.
  /// Without this, each [AppLifecycleState.resumed] after the system biometric sheet fires
  /// again (endless loop). Manual "Use biometrics" still calls
  /// [SecurityController.unlockWithBiometrics] directly.
  bool _didRunAutoResumeUnlock = false;

  @override
  void initState() {
    super.initState();
    _pinController = TextEditingController();
    _pinFocus = FocusNode();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _runUnlockPrompt());
  }

  bool _lifecycleIsResumed() {
    return SchedulerBinding.instance.lifecycleState ==
        AppLifecycleState.resumed;
  }

  /// Biometric prompt or PIN focus only after [AppLifecycleState.resumed], not while this route
  /// builds during backgrounding. Runs at most once per lock screen (see [_didRunAutoResumeUnlock]).
  /// When biometrics is on, do not auto-focus the PIN field — that briefly opens the keyboard
  /// and flickers behind the system biometric sheet.
  void _runUnlockPrompt() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      if (!_lifecycleIsResumed()) return;
      if (_didRunAutoResumeUnlock) return;
      _didRunAutoResumeUnlock = true;

      final Map<String, dynamic>? args = Get.arguments as Map<String, dynamic>?;
      final bool pinOnly = args?['pin_only'] ?? false;

      if (!pinOnly && _securityController.biometricsInUse.value) {
        _unlockWithBiometrics();
      } else {
        _pinFocus.requestFocus();
      }
    });
  }

  void _unlockWithBiometrics() {
    final Map<String, dynamic>? args = Get.arguments as Map<String, dynamic>?;
    _securityController.unlockWithBiometrics(
      isSettingsFlow: args?['reason'] != null,
      resumePreviousRoute: widget.resumePreviousRoute,
    );
  }

  Future<void> _confirmPin(String value) async {
    final bool confirmed = await _securityController.confirmPin(
      value,
      resumePreviousRoute: widget.resumePreviousRoute,
    );
    if (!mounted || confirmed) return;
    _pinController.clear();
    _pinFocus.requestFocus();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _runUnlockPrompt();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pinController.dispose();
    _pinFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double keyboardInset = MediaQuery.viewInsetsOf(context).bottom;

    return Obx(() {
      final AppPalette p = AppPalette.of(context);
      final bool turningOffPin =
          !widget.resumePreviousRoute && _securityController.fromSettings.value;
      final Map<String, dynamic>? args = Get.arguments as Map<String, dynamic>?;
      final String? authReason = args?['reason'];
      final bool appUnlock =
          widget.resumePreviousRoute || (!turningOffPin && authReason == null);

      final String appBarTitle = authReason != null
          ? 'Authenticate'
          : (turningOffPin ? 'Turn off PIN' : 'Unlock');
      final String headline = authReason != null
          ? 'Secure Area'
          : (turningOffPin ? 'Remove access PIN' : 'Welcome back');
      final String subtitle = authReason ??
          (turningOffPin
              ? 'Enter your current PIN to turn off app lock. You can set a PIN again anytime in Settings.'
              : 'Enter your 4-digit PIN to open Balanced.');

      final IconData heroIcon =
          turningOffPin ? Icons.lock_open_rounded : Icons.lock_rounded;
      final String cardLabel = turningOffPin ? 'Verify PIN' : 'Your PIN';
      final String cardHint =
          turningOffPin ? 'Enter the PIN you use today' : 'Four digits';

      return PopScope(
        canPop: !appUnlock,
        child: Scaffold(
          resizeToAvoidBottomInset: true,
          backgroundColor: p.background,
          appBar: AppBar(
            backgroundColor: p.background,
            elevation: 0,
            scrolledUnderElevation: 0,
            iconTheme: IconThemeData(color: p.textPrimary),
            title: Text(
              appBarTitle,
              style: Theme.of(context).textTheme.titleLarge!.copyWith(
                    color: p.textPrimary,
                  ),
            ),
            centerTitle: true,
            automaticallyImplyLeading: !appUnlock,
          ),
          body: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: MidnightGridPainter(
                      heightFraction: 1.0, gridLineColor: p.gridLine),
                ),
              ),
              SafeArea(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 24 + keyboardInset),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(child: PinHeroIcon(icon: heroIcon)),
                      const SizedBox(height: 22),
                      Text(
                        headline,
                        textAlign: TextAlign.center,
                        style:
                            Theme.of(context).textTheme.headlineSmall!.copyWith(
                                  color: p.textPrimary,
                                  letterSpacing: -0.4,
                                ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        subtitle,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                              height: 1.45,
                              color: p.textSecondary.withValues(alpha: 0.92),
                            ),
                      ),
                      const SizedBox(height: 28),
                      PinFieldCard(
                        label: cardLabel,
                        hint: cardHint,
                        field: PinInput(
                          fullWidth: true,
                          focusNode: _pinFocus,
                          autofocus: false,
                          onCompleted: _confirmPin,
                          onChanged: (_) {},
                          controller: _pinController,
                        ),
                      ),
                      if (_securityController.biometricsInUse.value) ...[
                        const SizedBox(height: 24),
                        Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  onTap: () {
                                    AppHaptics.light();
                                    _unlockWithBiometrics();
                                  },
                                  borderRadius: BorderRadius.circular(32),
                                  child: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Icon(
                                      Icons.fingerprint_rounded,
                                      size: 48,
                                      color: p.mint,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Use biometrics',
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall!
                                    .copyWith(
                                      fontWeight: FontWeight.w500,
                                      color: p.textSecondary.withValues(
                                        alpha: 0.95,
                                      ),
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}
