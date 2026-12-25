import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:prism_plurality/features/settings/providers/pin_lock_providers.dart';
import 'package:prism_plurality/shared/utils/haptics.dart';
import 'package:prism_plurality/features/settings/providers/settings_providers.dart';
import 'package:prism_plurality/features/settings/views/pin_input_screen.dart';
import 'package:prism_plurality/shared/widgets/app_shell.dart';
import 'package:prism_plurality/shared/widgets/prism_page_scaffold.dart';
import 'package:prism_plurality/shared/widgets/prism_section.dart';
import 'package:prism_plurality/shared/widgets/prism_section_card.dart';
import 'package:prism_plurality/shared/widgets/prism_switch_row.dart';
import 'package:prism_plurality/shared/widgets/prism_toast.dart';
import 'package:prism_plurality/shared/widgets/prism_top_bar.dart';
import 'package:prism_plurality/shared/extensions/app_localizations_extension.dart';
import 'package:prism_plurality/shared/theme/app_icons.dart';
import 'package:prism_plurality/shared/widgets/prism_chip.dart';
import 'package:prism_plurality/shared/widgets/prism_loading_state.dart';
import 'package:prism_plurality/shared/widgets/prism_inline_icon_button.dart';
import 'package:prism_plurality/shared/widgets/prism_list_row.dart';
import 'package:prism_plurality/shared/widgets/pin_numpad_button.dart';
import 'package:prism_plurality/shared/widgets/pin_numpad_metrics.dart';

/// Settings screen for PIN lock, biometric unlock, and auto-lock delay.
class PinLockSettingsScreen extends ConsumerStatefulWidget {
  const PinLockSettingsScreen({super.key});

  @override
  ConsumerState<PinLockSettingsScreen> createState() =>
      _PinLockSettingsScreenState();
}

class _PinLockSettingsScreenState extends ConsumerState<PinLockSettingsScreen> {
  bool _biometricToggleInFlight = false;

  void _showSetPinFlow() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const _SetPinFlowScreen(enablePinLock: true),
      ),
    );
  }

  void _changePinFlow() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const _SetPinFlowScreen(enablePinLock: false),
      ),
    );
  }

  Future<void> _removePin() async {
    final service = ref.read(pinLockServiceProvider);
    await service.clearPin();
    ref.invalidate(isPinSetProvider);
    unawaited(
      ref.read(settingsNotifierProvider.notifier).updatePinLockEnabled(false),
    );
    unawaited(
      ref
          .read(settingsNotifierProvider.notifier)
          .updateBiometricLockEnabled(false),
    );
    unawaited(ref.read(hardLockSyncOnAppLockProvider.notifier).set(false));
  }

  Future<void> _setBiometricLockEnabled(bool value) async {
    if (_biometricToggleInFlight) return;

    if (!value) {
      unawaited(
        ref
            .read(settingsNotifierProvider.notifier)
            .updateBiometricLockEnabled(false),
      );
      return;
    }

    setState(() => _biometricToggleInFlight = true);
    try {
      final available = await ref
          .read(pinLockServiceProvider)
          .isBiometricAvailable();
      if (!mounted) return;

      if (!available) {
        Haptics.selection();
        PrismToast.error(
          context,
          message: 'Biometric unlock is not available on this device.',
        );
        return;
      }

      await ref
          .read(settingsNotifierProvider.notifier)
          .updateBiometricLockEnabled(true);
    } finally {
      if (mounted) setState(() => _biometricToggleInFlight = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Guard: wait for settings to load before showing interactive controls.
    // Without this, pinLockEnabled defaults to false on cold start, which
    // would briefly show the toggle as off for users who have PIN enabled.
    final settingsLoaded = ref.watch(
      systemSettingsProvider.select((s) => s.hasValue),
    );
    final isPinEnabled = ref.watch(pinLockEnabledProvider);
    final biometricLockEnabled = ref.watch(biometricLockEnabledProvider);
    final autoLockDelay = ref.watch(autoLockDelaySecondsProvider);
    final isPinSetAsync = ref.watch(isPinSetProvider);
    final hardLockSyncAsync = ref.watch(hardLockSyncOnAppLockProvider);
    final screenPrivacyAsync = ref.watch(screenPrivacyEnabledProvider);
    final targetPlatform = ref.watch(targetPlatformProvider);
    // Use Riverpod's targetPlatformProvider (not dart:io Platform) so the
    // gate respects test overrides and Theme.of(context).platform-style
    // changes in the surrounding app.
    final screenPrivacySupported =
        targetPlatform == TargetPlatform.android ||
        targetPlatform == TargetPlatform.iOS;
    final showScreenPrivacy =
        screenPrivacySupported && screenPrivacyAsync.hasValue;
    final screenPrivacySubtitle = targetPlatform == TargetPlatform.iOS
        ? context.l10n.screenPrivacyToggleSubtitleIos
        : context.l10n.screenPrivacyToggleSubtitleAndroid;

    final pinSet = isPinSetAsync.value ?? false;
    final pinReady = isPinEnabled && pinSet;
    final biometricPlatformSupported =
        targetPlatform == TargetPlatform.android ||
        targetPlatform == TargetPlatform.iOS;
    final canOfferBiometricToggle =
        biometricLockEnabled || biometricPlatformSupported;
    final hardLockSyncEnabled = hardLockSyncAsync.value ?? false;

    if (!settingsLoaded) {
      return PrismPageScaffold(
        topBar: PrismTopBar(
          title: context.l10n.privacySecurityTitle,
          showBackButton: true,
        ),
        body: const PrismLoadingState(),
      );
    }

    return PrismPageScaffold(
      topBar: PrismTopBar(
        title: context.l10n.privacySecurityTitle,
        showBackButton: true,
      ),
      bodyPadding: EdgeInsets.zero,
      body: ListView(
        padding: EdgeInsets.only(bottom: NavBarInset.of(context)),
        children: [
          // Screen Privacy — global toggle that drives the platform
          // secure-display flag (FLAG_SECURE on Android, secure-text-field
          // overlay on iOS). Hidden on platforms without support and while
          // the SharedPreferences read is still pending to avoid a flash
          // of the wrong state.
          if (showScreenPrivacy)
            PrismSection(
              title: context.l10n.screenPrivacySection,
              child: PrismSectionCard(
                child: PrismSwitchRow(
                  icon: AppIcons.visibilityOff,
                  iconColor: Colors.indigo,
                  title: context.l10n.screenPrivacyToggleTitle,
                  subtitle: screenPrivacySubtitle,
                  value: screenPrivacyAsync.value!,
                  onChanged: (value) {
                    unawaited(
                      ref
                          .read(screenPrivacyEnabledProvider.notifier)
                          .set(value),
                    );
                  },
                ),
              ),
            ),

          // PIN toggle
          PrismSection(
            title: context.l10n.pinLockSection,
            child: PrismSectionCard(
              child: Column(
                children: [
                  PrismSwitchRow(
                    icon: AppIcons.lockOutline,
                    iconColor: Colors.indigo,
                    title: context.l10n.pinLockEnableTitle,
                    subtitle: context.l10n.pinLockEnableSubtitle,
                    value: isPinEnabled && pinSet,
                    onChanged: (value) {
                      if (value) {
                        _showSetPinFlow();
                      } else {
                        _removePin();
                      }
                    },
                  ),
                ],
              ),
            ),
          ),

          // Unlock options (disabled until PIN is set).
          Opacity(
            opacity: pinReady ? 1.0 : 0.5,
            child: PrismSection(
              title: context.l10n.pinLockUnlockOptionsSection,
              child: PrismSectionCard(
                child: Column(
                  children: [
                    if (canOfferBiometricToggle) ...[
                      PrismSwitchRow(
                        icon: AppIcons.fingerprint,
                        iconColor: Colors.teal,
                        title: context.l10n.pinLockBiometricTitle,
                        subtitle: pinReady
                            ? context.l10n.pinLockBiometricSubtitle
                            : context.l10n.pinLockBiometricDisabledSubtitle,
                        value: biometricLockEnabled,
                        enabled: pinReady && !_biometricToggleInFlight,
                        onChanged: _setBiometricLockEnabled,
                      ),
                      const Divider(height: 1, indent: 56, endIndent: 12),
                    ],
                    PrismSwitchRow(
                      icon: AppIcons.duotoneLock,
                      iconColor: Colors.indigo,
                      title: context.l10n.pinLockHardSyncLockTitle,
                      subtitle: pinReady
                          ? context.l10n.pinLockHardSyncLockSubtitle
                          : context.l10n.pinLockHardSyncLockDisabledSubtitle,
                      value: hardLockSyncEnabled && pinReady,
                      enabled: pinReady && hardLockSyncAsync.hasValue,
                      onChanged: (value) {
                        unawaited(
                          ref
                              .read(hardLockSyncOnAppLockProvider.notifier)
                              .set(value),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Auto-lock delay
          if (pinReady)
            PrismSection(
              title: context.l10n.pinLockAutoLockSection,
              child: PrismSectionCard(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 6, bottom: 8),
                        child: Text(
                          context.l10n.pinLockAfterLeaving,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final entry in {
                            0: context.l10n.pinLockInstant,
                            15: context.l10n.pinLock15s,
                            60: context.l10n.pinLock1m,
                            300: context.l10n.pinLock5m,
                            900: context.l10n.pinLock15m,
                          }.entries)
                            PrismChip(
                              label: entry.value,
                              selected: autoLockDelay == entry.key,
                              onTap: () => ref
                                  .read(settingsNotifierProvider.notifier)
                                  .updateAutoLockDelaySeconds(entry.key),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Change PIN / Remove PIN buttons
          if (pinReady)
            PrismSection(
              title: context.l10n.pinLockManageSection,
              child: PrismSectionCard(
                child: Column(
                  children: [
                    PrismListRow(
                      leading: Icon(AppIcons.pinOutlined),
                      title: Text(context.l10n.pinLockChange),
                      trailing: Icon(AppIcons.chevronRightRounded, size: 20),
                      onTap: _changePinFlow,
                    ),
                    const Divider(height: 1, indent: 56, endIndent: 12),
                    PrismListRow(
                      leading: Icon(
                        AppIcons.deleteOutline,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      title: Text(
                        context.l10n.pinLockRemove,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      onTap: _removePin,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Two-step set-PIN flow: set then confirm.
class _SetPinFlowScreen extends StatefulWidget {
  const _SetPinFlowScreen({required this.enablePinLock});

  final bool enablePinLock;

  @override
  State<_SetPinFlowScreen> createState() => _SetPinFlowScreenState();
}

class _SetPinFlowScreenState extends State<_SetPinFlowScreen> {
  String? _pendingPin;

  @override
  Widget build(BuildContext context) {
    if (_pendingPin == null) {
      // Step 1: Set PIN. Each step is keyed so confirm starts with an empty
      // entry instead of reusing the set step's state.
      return _CapturePinScreen(
        key: const ValueKey(PinInputMode.set),
        mode: PinInputMode.set,
        onPinEntered: (pin) {
          setState(() => _pendingPin = pin);
        },
      );
    }

    // Step 2: Confirm PIN
    return _CapturePinScreen(
      key: const ValueKey(PinInputMode.confirm),
      mode: PinInputMode.confirm,
      pinToConfirm: _pendingPin,
      onPinEntered: (pin) async {
        // A same-frame system back can pop this flow mid-store, so finish
        // through the container (not a widget ref) and pop only while still
        // on top; a second pop would close the settings screen instead.
        final container = ProviderScope.containerOf(context, listen: false);
        final route = ModalRoute.of(context);
        final enablePinLock = widget.enablePinLock;
        await container.read(pinLockServiceProvider).storePin(pin);
        container.invalidate(isPinSetProvider);
        if (enablePinLock) {
          await container
              .read(settingsNotifierProvider.notifier)
              .updatePinLockEnabled(true);
        }
        if (!context.mounted || route?.isCurrent != true) return;
        Navigator.of(context).pop();
      },
    );
  }
}

/// Wraps PinInputScreen but captures the entered PIN string.
class _CapturePinScreen extends StatefulWidget {
  const _CapturePinScreen({
    super.key,
    required this.mode,
    required this.onPinEntered,
    this.pinToConfirm,
  });

  final PinInputMode mode;

  /// Awaited before further input is accepted, so a slow store can't overlap
  /// a second one.
  final FutureOr<void> Function(String pin) onPinEntered;
  final String? pinToConfirm;

  @override
  State<_CapturePinScreen> createState() => _CapturePinScreenState();
}

class _CapturePinScreenState extends State<_CapturePinScreen>
    with TickerProviderStateMixin {
  String _pin = '';
  static const _pinLength = 6;
  static const double _keySize = 72;
  bool _isSubmitting = false;

  late AnimationController _shakeController;
  late Animation<double> _shakeAnimation;

  late AnimationController _dotController;
  late Animation<double> _dotScaleAnim;
  int? _lastFilledDotIndex;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _shakeAnimation =
        TweenSequence<double>([
          TweenSequenceItem(tween: Tween(begin: 0, end: -12), weight: 1),
          TweenSequenceItem(tween: Tween(begin: -12, end: 12), weight: 2),
          TweenSequenceItem(tween: Tween(begin: 12, end: -8), weight: 2),
          TweenSequenceItem(tween: Tween(begin: -8, end: 8), weight: 2),
          TweenSequenceItem(tween: Tween(begin: 8, end: 0), weight: 1),
        ]).animate(
          CurvedAnimation(parent: _shakeController, curve: Curves.easeInOut),
        );
    _dotController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _dotScaleAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.2), weight: 1),
      TweenSequenceItem(tween: Tween(begin: 1.2, end: 1.0), weight: 1),
    ]).animate(_dotController);
  }

  @override
  void dispose() {
    _shakeController.dispose();
    _dotController.dispose();
    super.dispose();
  }

  String _title(BuildContext context) {
    return switch (widget.mode) {
      PinInputMode.set => context.l10n.pinLockSetTitle,
      PinInputMode.confirm => context.l10n.pinLockConfirmTitle,
      PinInputMode.unlock => context.l10n.pinLockEnterTitle,
    };
  }

  String _subtitle(BuildContext context) {
    return switch (widget.mode) {
      PinInputMode.set => context.l10n.pinLockSetSubtitle,
      PinInputMode.confirm => context.l10n.pinLockConfirmSubtitle,
      PinInputMode.unlock => context.l10n.pinLockUnlockSubtitle,
    };
  }

  void _onDigit(String digit) {
    if (_isSubmitting || _pin.length >= _pinLength) return;
    Haptics.light();
    setState(() => _pin += digit);
    if (!MediaQuery.of(context).disableAnimations) {
      setState(() => _lastFilledDotIndex = _pin.length - 1);
      _dotController.forward(from: 0);
    }
    if (_pin.length == _pinLength) {
      _onPinComplete();
    }
  }

  void _onBackspace() {
    if (_isSubmitting || _pin.isEmpty) return;
    Haptics.selection();
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _onPinComplete() {
    if (_isSubmitting) return;
    if (widget.mode == PinInputMode.confirm && _pin != widget.pinToConfirm) {
      _showError();
      return;
    }
    unawaited(_submit(_pin));
  }

  Future<void> _submit(String pin) async {
    setState(() => _isSubmitting = true);
    try {
      await widget.onPinEntered(pin);
    } catch (_) {
      if (mounted) _showError();
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showError() {
    HapticFeedback.heavyImpact();
    _shakeController.forward(from: 0);
    setState(() {
      _pin = '';
      _lastFilledDotIndex = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accentColor = theme.colorScheme.primary;

    final backButton = Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.only(left: 8, top: 8),
        child: PrismInlineIconButton(
          icon: AppIcons.arrowBack,
          iconSize: 20,
          tooltip: context.l10n.back,
          // The null here lags a frame behind the final digit, so
          // the tap re-checks.
          onPressed: _isSubmitting
              ? null
              : () {
                  if (!_isSubmitting) Navigator.of(context).pop();
                },
        ),
      ),
    );

    final header = <Widget>[
      Text(
        _title(context),
        style: theme.textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.bold,
        ),
      ),
      const SizedBox(height: 8),
      Text(
        _subtitle(context),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ];

    final dots = AnimatedBuilder(
      animation: _shakeAnimation,
      builder: (context, child) => Transform.translate(
        offset: Offset(_shakeAnimation.value, 0),
        child: child,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(_pinLength, (i) {
          final filled = i < _pin.length;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: AnimatedBuilder(
              animation: _dotScaleAnim,
              builder: (context, child) => Transform.scale(
                scale: i == _lastFilledDotIndex ? _dotScaleAnim.value : 1.0,
                child: child,
              ),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: filled
                      ? accentColor
                      : accentColor.withValues(alpha: 0.15),
                ),
              ),
            ),
          );
        }),
      ),
    );

    final pad = Padding(
      padding: EdgeInsets.symmetric(horizontal: _padHorizontalPadding(context)),
      child: Column(
        children: [
          for (var row = 0; row < 4; row++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: _buildRow(context, row),
              ),
            ),
        ],
      ),
    );

    // The pad grows with the digit's line box, so the fit is measured against
    // the height actually available (keyboard included) instead of guessed from
    // the text scale: a short window can overflow at 1x, a tall one can fit at
    // 3x. When the content fits, IntrinsicHeight hands the column a tight
    // viewport height and the Spacer weights below reproduce the existing
    // centred layout exactly; when it does not, the same children scroll and the
    // whole flow stays reachable.
    final content = Column(
      children: [
        backButton,
        const Spacer(flex: 2),
        ...header,
        const SizedBox(height: 40),
        dots,
        const Spacer(flex: 2),
        pad,
        const Spacer(),
      ],
    );

    final screen = Material(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (!constraints.maxHeight.isFinite) return content;
            final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
            final availableHeight = math.max(
              0.0,
              constraints.maxHeight - keyboardInset,
            );
            return SizedBox(
              height: availableHeight,
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: availableHeight),
                  child: IntrinsicHeight(child: content),
                ),
              ),
            );
          },
        ),
      ),
    );
    return PopScope(canPop: !_isSubmitting, child: screen);
  }

  /// Side padding of the pad: 40dp, given up only as far as three keys need.
  ///
  /// Keys widen with the digit at large text, and three of them no longer fit
  /// between 40dp margins on a 320dp phone. Measured from the window because the
  /// pad sits under an [IntrinsicHeight], which cannot host a [LayoutBuilder].
  double _padHorizontalPadding(BuildContext context) {
    const defaultPadding = 40.0;
    const keyGap = 8.0;
    final keysWidth =
        3 *
        pinNumpadKeyExtent(
          context,
          size: _keySize,
          style: PinNumpadButton.digitStyle(context),
        ).width;
    final availableWidth =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    if (keysWidth <= availableWidth - 2 * defaultPadding) {
      return defaultPadding;
    }
    // spaceEvenly puts a gap on both sides of every key.
    return ((availableWidth - keysWidth - 4 * keyGap) / 2).clamp(
      0.0,
      defaultPadding,
    );
  }

  List<Widget> _buildRow(BuildContext context, int row) {
    if (row < 3) {
      return List.generate(3, (col) {
        final digit = '${row * 3 + col + 1}';
        return PinNumpadButton(
          label: digit,
          onTap: () => _onDigit(digit),
          size: _keySize,
        );
      });
    }
    return [
      const SizedBox(width: _keySize, height: _keySize),
      PinNumpadButton(label: '0', onTap: () => _onDigit('0'), size: _keySize),
      PinNumpadButton(
        icon: AppIcons.backspaceOutlined,
        onTap: _onBackspace,
        size: _keySize,
        semanticLabel: context.l10n.delete,
      ),
    ];
  }
}
