import 'package:flutter_test/flutter_test.dart';
import 'package:sakura_tv/widgets/player_shortcut_controller.dart';

void main() {
  test('HoldForward2xController: short press D / ArrowRight triggers short forward only', () async {
    var shortCount = 0;
    var enter2x = 0;
    var exit2x = 0;

    final ctrl = HoldForward2xController(
      holdThreshold: const Duration(milliseconds: 120),
      onShortForward: () => shortCount++,
      onEnterHold2x: () => enter2x++,
      onExitHold2x: () => exit2x++,
    );

    ctrl.onKeyDown('keyD');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    ctrl.onKeyUp('keyD');

    expect(shortCount, 1);
    expect(enter2x, 0);
    expect(exit2x, 0);
    expect(ctrl.isHolding2x, isFalse);

    // Wait past hold threshold to ensure timer was properly cancelled
    await Future<void>.delayed(const Duration(milliseconds: 140));
    expect(enter2x, 0);
    ctrl.dispose();
  });

  test('HoldForward2xController: long press D / ArrowRight enters 2x, ignores repeats, exits without seeking', () async {
    var shortCount = 0;
    var enter2x = 0;
    var exit2x = 0;

    final ctrl = HoldForward2xController(
      holdThreshold: const Duration(milliseconds: 100),
      onShortForward: () => shortCount++,
      onEnterHold2x: () => enter2x++,
      onExitHold2x: () => exit2x++,
    );

    ctrl.onKeyDown('arrowRight');
    // Simulate OS key repeats while held
    await Future<void>.delayed(const Duration(milliseconds: 40));
    ctrl.onKeyDown('arrowRight');
    await Future<void>.delayed(const Duration(milliseconds: 90));

    expect(ctrl.isHolding2x, isTrue);
    expect(enter2x, 1);
    expect(shortCount, 0);

    // Release restores speed without firing short forward
    ctrl.onKeyUp('arrowRight');
    expect(ctrl.isHolding2x, isFalse);
    expect(exit2x, 1);
    expect(shortCount, 0);
    ctrl.dispose();
  });

  test('HoldForward2xController: cancel safely exits 2x on focus loss/dispose', () async {
    var shortCount = 0;
    var exit2x = 0;

    final ctrl = HoldForward2xController(
      holdThreshold: const Duration(milliseconds: 60),
      onShortForward: () => shortCount++,
      onEnterHold2x: () {},
      onExitHold2x: () => exit2x++,
    );

    ctrl.onKeyDown('keyD');
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(ctrl.isHolding2x, isTrue);

    ctrl.cancel();
    expect(ctrl.isHolding2x, isFalse);
    expect(exit2x, 1);
    expect(shortCount, 0);
  });

  test('VolumeMemoryState: mute restores prior non-zero volume and clamps range', () {
    final vol = VolumeMemoryState(initialVolume: 72.0);
    expect(vol.isMuted, isFalse);

    expect(vol.toggleMute(), 0.0);
    expect(vol.isMuted, isTrue);

    expect(vol.toggleMute(), 72.0);
    expect(vol.isMuted, isFalse);

    expect(vol.stepBy(50.0), 100.0);
    expect(vol.stepBy(-120.0), 0.0);
    expect(vol.isMuted, isTrue);
    // Unmuting after dragging to 0 restores last non-zero volume (100.0)
    expect(vol.toggleMute(), 100.0);
  });

  test('shouldSuspendHeavyShadersForRate suspends at 1.5x/2.0x and restores at <=1.25x', () {
    expect(shouldSuspendHeavyShadersForRate(0.5), isFalse);
    expect(shouldSuspendHeavyShadersForRate(1.0), isFalse);
    expect(shouldSuspendHeavyShadersForRate(1.25), isFalse);
    expect(shouldSuspendHeavyShadersForRate(1.5), isTrue);
    expect(shouldSuspendHeavyShadersForRate(2.0), isTrue);
  });

  test('SeekGuardState blocks stale pre-seek positions and releases on arrival or timeout', () {
    final guard = SeekGuardState();
    guard.markSeek(const Duration(seconds: 75), nowMs: 1000, guardWindowMs: 1200);

    // 刚 seek 后 mpv 仍在吐出旧位置 60s -> 必须拦截不回弹
    expect(guard.shouldIgnoreStreamPosition(const Duration(seconds: 60), nowMs: 1100), isTrue);
    expect(guard.shouldIgnoreStreamPosition(const Duration(seconds: 61), nowMs: 1500), isTrue);
    expect(guard.pendingTarget, const Duration(seconds: 75));

    // mpv 到达目标附近 74.5s -> 立即放行并解除锁定
    expect(guard.shouldIgnoreStreamPosition(const Duration(milliseconds: 74500), nowMs: 1600), isFalse);
    expect(guard.pendingTarget, isNull);

    // 超时后也自动放行，不会永久锁死
    guard.markSeek(const Duration(seconds: 90), nowMs: 2000, guardWindowMs: 1000);
    expect(guard.shouldIgnoreStreamPosition(const Duration(seconds: 60), nowMs: 3100), isFalse);
    expect(guard.pendingTarget, isNull);
  });

  test('computeSuperResOutputSize scales 720p/1080p past 1.2x Anime4K threshold with even dimensions', () {
    // 720p -> 1080p (1.5x > 1.2x)
    final s720 = computeSuperResOutputSize(1280, 720, isMobile: true);
    expect(s720, isNotNull);
    expect(s720!.width, 1920);
    expect(s720.height, 1080);

    // 1080p -> 2560x1440 (1.333x > 1.2x，匹配 iPhone Retina 且不爆显存)
    final s1080 = computeSuperResOutputSize(1920, 1080, isMobile: true);
    expect(s1080, isNotNull);
    expect(s1080!.width, 2560);
    expect(s1080.height, 1440);
    expect(s1080.width % 2, 0);
    expect(s1080.height % 2, 0);

    // 4K 源已达上限，无需再放大
    expect(computeSuperResOutputSize(3840, 2160, isMobile: true), isNull);
    expect(computeSuperResOutputSize(0, 1080, isMobile: false), isNull);
  });
}
