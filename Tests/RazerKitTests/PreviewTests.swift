import Testing
@testable import RazerKit

@Suite struct PreviewTests {
    let red = RGB(255, 0, 0), blue = RGB(0, 0, 255)

    @Test func huesGoRoundTheWheel() {
        #expect(EffectPreview.hue(0) == red && EffectPreview.hue(1) == red)
        #expect(EffectPreview.hue(1.0 / 3) == RGB(0, 255, 0) && EffectPreview.hue(2.0 / 3) == blue)
        #expect(EffectPreview.hue(-1.0 / 3) == blue)
    }

    @Test func steadyEffectsStayPut() {
        for t in [0.0, 1.7, 90] {
            #expect(EffectPreview.colour(.solid(red), x: 0.2, time: t) == red)
            #expect(EffectPreview.colour(.off, x: 0.2, time: t) == .black)
        }
    }

    @Test func breathingFadesOutAndTakesTurns() {
        let e = Effect.breathing([red, blue])
        #expect(EffectPreview.colour(e, x: 0, time: 0) == .black)
        #expect(EffectPreview.colour(e, x: 0, time: 2) == red)
        #expect(EffectPreview.colour(e, x: 0, time: 6) == blue)
    }

    @Test func waveMovesBothWays() {
        let right = Effect.wave(reversed: false), left = Effect.wave(reversed: true)
        #expect(EffectPreview.colour(right, x: 0, time: 0) != EffectPreview.colour(right, x: 0.5, time: 0))
        #expect(EffectPreview.colour(right, x: 0.5, time: 0.3) == EffectPreview.colour(left, x: 0.5, time: -0.3))
    }

    @Test func twinklingLightsDifferButRepeat() {
        for e in [Effect.starlight([red], speed: 2), .reactive(red, speed: 4)] {   // each light by itself
            let now = (0..<100).map { EffectPreview.colour(e, x: 0, seed: $0, time: 3) }
            #expect(Set(now).count > 5 && now.contains(.black))
            #expect(now == (0..<100).map { EffectPreview.colour(e, x: 0, seed: $0, time: 3) })
        }
    }
}
