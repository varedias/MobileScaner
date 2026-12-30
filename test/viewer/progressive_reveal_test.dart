import 'package:flutter_test/flutter_test.dart';
import 'package:pointtrail_flutter/viewer/progressive_reveal.dart';
import 'package:pointtrail_flutter/viewer/viewer_settings.dart';

/// v0.47 渐进显示纯策略：流畅上限/完整目标、几何增长、帧耗时反馈（保持/回退）、
/// 完整模式不放弃、取消/重定目标。
void main() {
  group('ProgressiveRevealRamp target', () {
    test(
      'small cloud fits the gesture budget → target is the full display set',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
        );
        expect(r.targetFor(20000, false), 20000);
        expect(r.targetFor(20000, true), 20000);
        expect(r.targetFor(0, false), 0);
      },
    );

    test(
      'smooth mode caps at smoothCap; full mode targets all display points',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
        );
        expect(r.targetFor(29791, false), 29791);
        expect(r.targetFor(3740417, false), 300000);
        expect(r.targetFor(3740417, true), 3740417);
      },
    );

    test(
      'smoothCap below gesture budget never reduces the target below it',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 10000,
        );
        expect(r.targetFor(50000, false), 25000);
        expect(r.targetFor(50000, true), 50000);
      },
    );

    test('custom smooth cap (test injection) applies as target', () {
      final r = ProgressiveRevealRamp(
        interactionBudget: 25000,
        smoothCap: 26000,
      );
      expect(r.targetFor(29791, false), 26000);
      expect(r.targetFor(29791, true), 29791);
    });
  });

  group('reset / beginRamp / cancel', () {
    test('reset jumps immediately to the target without ramping', () {
      final r = ProgressiveRevealRamp(
        interactionBudget: 25000,
        smoothCap: 300000,
      );
      r.reset(displayPoints: 3740417, showFull: false);
      expect(r.hasRun, isTrue);
      expect(r.active, isFalse);
      expect(r.budget, 300000);
      expect(r.target, 300000);
      expect(r.tick().changed, isFalse);
    });

    test(
      'beginRamp starts at 25k and is active only when target is larger',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
        );
        r.beginRamp(displayPoints: 3740417, showFull: false);
        expect(r.budget, 25000);
        expect(r.active, isTrue);
        expect(r.target, 300000);

        final small = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
        );
        small.beginRamp(displayPoints: 20000, showFull: false);
        expect(small.budget, 20000);
        expect(small.active, isFalse);
        expect(small.target, 20000);
      },
    );

    test('cancelRamp keeps the current budget and stops growing', () {
      final r = ProgressiveRevealRamp(
        interactionBudget: 25000,
        smoothCap: 300000,
      );
      r.beginRamp(displayPoints: 3740417, showFull: false);
      r.tick();
      final held = r.budget;
      r.cancelRamp();
      expect(r.active, isFalse);
      expect(r.budget, held);
      final step = r.tick(frameWorkMs: 1);
      expect(step.changed, isFalse);
      expect(step.settled, isTrue);
      expect(r.budget, held);
    });

    test(
      'fromBudget continues from the current budget when switching to full',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
        );
        r.beginRamp(displayPoints: 3740417, showFull: true, fromBudget: 120000);
        expect(r.budget, 120000);
        expect(r.target, 3740417);
        expect(r.active, isTrue);
      },
    );
  });

  group('smooth mode growth and frame-time feedback', () {
    test(
      'unmeasured/fast frames grow geometrically until target then settle',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
        );
        r.beginRamp(displayPoints: 3740417, showFull: false);
        var s = r.tick();
        expect(s.changed, isTrue);
        expect(r.budget, 42500);
        expect(r.active, isTrue);
        s = r.tick(frameWorkMs: 10);
        expect(r.budget, 72250);
        expect(r.active, isTrue);
        expect(s.backedOff, isFalse);
        var guard = 0;
        while (r.budget < 300000 && guard++ < 30) {
          r.tick(frameWorkMs: 12);
        }
        expect(r.budget, 300000);
        expect(
          r.active,
          isTrue,
          reason: 'target frame still needs one timing check',
        );
        s = r.tick(frameWorkMs: 12);
        expect(s.settled, isTrue);
        expect(r.active, isFalse);
        expect(r.budget, 300000);
      },
    );

    test(
      'hard-slow frame backs off immediately to the last fast budget and settles',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
          softFrameMs: 24,
          hardFrameMs: 42,
        );
        r.beginRamp(displayPoints: 3740417, showFull: false);
        r.tick(); // fast → 42,500, safe=25,000
        expect(r.budget, 42500);
        final s = r.tick(frameWorkMs: 50);
        expect(s.changed, isTrue);
        expect(s.backedOff, isTrue);
        expect(s.settled, isTrue);
        expect(r.budget, 25000);
        expect(r.active, isFalse);
      },
    );

    test('two soft-slow ticks hold then back off to the last fast budget', () {
      final r = ProgressiveRevealRamp(
        interactionBudget: 25000,
        smoothCap: 300000,
        softFrameMs: 24,
        hardFrameMs: 42,
      );
      r.beginRamp(displayPoints: 3740417, showFull: false);
      r.tick(); // fast → 42,500
      var s = r.tick(frameWorkMs: 30);
      expect(s.changed, isFalse);
      expect(s.settled, isFalse);
      expect(r.budget, 42500);
      s = r.tick(frameWorkMs: 30);
      expect(s.changed, isTrue);
      expect(s.backedOff, isTrue);
      expect(s.settled, isTrue);
      expect(r.budget, 25000);
    });

    test('a single soft-slow tick followed by a fast one keeps growing', () {
      final r = ProgressiveRevealRamp(
        interactionBudget: 25000,
        smoothCap: 300000,
        softFrameMs: 24,
        hardFrameMs: 42,
      );
      r.beginRamp(displayPoints: 3740417, showFull: false);
      r.tick(); // 42,500
      expect(r.tick(frameWorkMs: 30).changed, isFalse);
      final next = r.tick(frameWorkMs: 12); // fast → 72,250
      expect(next.changed, isTrue);
      expect(r.budget, 72250);
      expect(r.active, isTrue);
    });

    test(
      'target frame that is hard-slow backs off to the last fast budget',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 26000,
          softFrameMs: 24,
          hardFrameMs: 42,
        );
        r.beginRamp(displayPoints: 29791, showFull: false);
        final grow = r.tick(); // 25k → target 26k
        expect(grow.changed, isTrue);
        expect(r.budget, 26000);
        expect(r.active, isTrue);
        final s = r.tick(frameWorkMs: 70);
        expect(s.backedOff, isTrue);
        expect(s.settled, isTrue);
        expect(r.budget, 25000);
        expect(r.active, isFalse);
      },
    );

    test(
      'hard frames at the base budget settle at the base instead of looping',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
          softFrameMs: 24,
          hardFrameMs: 42,
          maxSlowTicks: 2,
        );
        r.beginRamp(displayPoints: 3740417, showFull: false);
        expect(r.tick(frameWorkMs: 80).changed, isFalse);
        final s = r.tick(frameWorkMs: 80);
        expect(s.settled, isTrue);
        expect(r.active, isFalse);
        expect(r.budget, 25000);
      },
    );
  });

  group('full mode', () {
    test(
      'full mode keeps ramping to all points even with slow frames and never backs off',
      () {
        final r = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
          softFrameMs: 24,
          hardFrameMs: 42,
        );
        r.beginRamp(displayPoints: 3740417, showFull: true);
        var guard = 0;
        var sawBackoff = false;
        var last = r.budget;
        while (r.active && guard++ < 100) {
          final s = r.tick(frameWorkMs: 120);
          sawBackoff = sawBackoff || s.backedOff;
          expect(
            r.budget,
            greaterThanOrEqualTo(last),
            reason: 'full mode never shrinks',
          );
          last = r.budget;
        }
        expect(sawBackoff, isFalse);
        expect(r.target, 3740417);
        expect(r.budget, 3740417);
        expect(r.active, isFalse);
        expect(guard, lessThan(100));
      },
    );

    test(
      'full mode with fast frames grows faster than slow frames, same target',
      () {
        final fast = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
        );
        final slow = ProgressiveRevealRamp(
          interactionBudget: 25000,
          smoothCap: 300000,
        );
        fast.beginRamp(displayPoints: 1000000, showFull: true);
        slow.beginRamp(displayPoints: 1000000, showFull: true);
        fast.tick(frameWorkMs: 10);
        slow.tick(frameWorkMs: 60);
        expect(fast.budget, greaterThan(slow.budget));
        expect(fast.target, slow.target);
      },
    );
  });

  test(
    'defaults come from viewer_settings constants (25k gesture / 300k smooth cap)',
    () {
      final r = ProgressiveRevealRamp();
      expect(r.interactionBudget, kViewerInteractionPointLimit);
      expect(r.smoothCap, kViewerProgressiveSmoothPointLimit);
      expect(
        kViewerProgressiveSmoothPointLimit,
        greaterThanOrEqualTo(kViewerInteractionPointLimit),
      );
      expect(r.softFrameMs, kViewerProgressiveSoftFrameMs);
      expect(r.hardFrameMs, kViewerProgressiveHardFrameMs);
    },
  );

  group('LiveStartupRevealRamp', () {
    test('starts at the baseline, grows with smoothstep, then settles', () {
      final r = LiveStartupRevealRamp(
        startBudget: 1000,
        steadyBudget: 25000,
        durationMs: 1000,
      );
      expect(r.started, isFalse);
      expect(r.active, isFalse);
      r.begin();
      expect(r.started, isTrue);
      expect(r.active, isTrue);
      expect(r.budget, 1000);
      // smoothstep(0.25) = 0.15625 → 1000 + 24000×0.15625 = 4750.
      expect(r.step(250), 4750);
      expect(r.active, isTrue);
      // smoothstep(0.5) = 0.5 → midpoint of the budget span.
      expect(r.step(250), 13000);
      expect(r.active, isTrue);
      expect(r.step(500), 25000);
      expect(r.active, isFalse);
      expect(r.started, isTrue);
      expect(r.step(500), 25000, reason: 'settled budget never overshoots');

      r.begin();
      expect(r.budget, 1000);
      expect(r.active, isTrue);
      r.cancel();
      expect(r.started, isFalse);
      expect(r.active, isFalse);
    });

    test('zero duration or an already-steady start needs no ramp', () {
      final zero = LiveStartupRevealRamp(
        startBudget: 1000,
        steadyBudget: 1000,
        durationMs: 6000,
      );
      zero.begin();
      expect(zero.active, isFalse);
      zero.cancel();
      final noDuration = LiveStartupRevealRamp(
        startBudget: 1000,
        steadyBudget: 25000,
        durationMs: 0,
      );
      noDuration.begin();
      expect(noDuration.active, isFalse);
      expect(noDuration.budget, 1000);
    });
  });
}
