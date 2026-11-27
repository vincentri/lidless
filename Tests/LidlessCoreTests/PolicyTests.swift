import Foundation
import Testing
@testable import LidlessCore

func inputs(holding: Bool = true, onBattery: Bool = true, pct: Int? = 50, min: Int = 10,
            thermal: ProcessInfo.ThermalState = .nominal) -> PowerInputs {
    PowerInputs(holding: holding, onBattery: onBattery, batteryPercent: pct, batteryMin: min, thermal: thermal)
}

@Test func notHoldingMeansSleep() {
    #expect(decide(inputs(holding: false)) == (false, nil))
}

@Test func holdingKeepsAwake() {
    #expect(decide(inputs()) == (true, nil))
}

@Test func thermalAlwaysWins() {
    #expect(decide(inputs(thermal: .serious)) == (false, .thermal))
    #expect(decide(inputs(onBattery: false, min: 0, thermal: .critical)) == (false, .thermal))
    #expect(decide(inputs(thermal: .fair)) == (true, nil))
}

@Test func batteryGuard() {
    #expect(decide(inputs(pct: 10)) == (false, .battery))
    #expect(decide(inputs(pct: 11)) == (true, nil))
    // Plugged in: low battery is fine.
    #expect(decide(inputs(onBattery: false, pct: 5)) == (true, nil))
    // 0 disables the guard.
    #expect(decide(inputs(pct: 1, min: 0)) == (true, nil))
    // Unknown percent: don't guess.
    #expect(decide(inputs(pct: nil)) == (true, nil))
}

@Test func lineBufferSplitsAndCaps() {
    var b = LineBuffer()
    #expect(b.append(Data("a\nb".utf8)) == [Data("a".utf8)])
    #expect(b.append(Data("c\n".utf8)) == [Data("bc".utf8)])
    _ = b.append(Data(repeating: 0x41, count: Lidless.maxLine + 1))
    #expect(b.append(Data("x\n".utf8)) == [Data("x".utf8)])
}

@Test func protocolRoundTrip() throws {
    let line = encodeLine(HelperEvent(awake: false, reason: .battery))
    let back = try JSONDecoder().decode(HelperEvent.self, from: line.dropLast())
    #expect(back == HelperEvent(awake: false, reason: .battery))
}

@Test func versionCompare() {
    #expect(isNewer("v1.2.10", than: "1.2.9"))
    #expect(!isNewer("1.0.0", than: "1.0.0"))
    #expect(!isNewer("0.9", than: "1.0.0"))
    #expect(isNewer("1.0.1", than: "1.0"))
}
