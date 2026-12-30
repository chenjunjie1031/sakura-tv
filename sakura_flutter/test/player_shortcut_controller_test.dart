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
}
