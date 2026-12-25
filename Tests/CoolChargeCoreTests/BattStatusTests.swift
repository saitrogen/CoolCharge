import Testing
@testable import CoolChargeCore

@Test func parsesInstalledVersion080Status() {
    let text = """
    Charging status:
      Control mode: firmware-managed
      Charge limit active: ✔
      Use power adapter: ✔

    Battery configuration:
      Upper limit: 80%
      Lower limit: 78%

    Hardware compatibility:
      Charge control mode: firmware
    """
    #expect(BattStatus.parse(text) == BattStatus(controlMode: .firmware, upperLimit: 80, lowerLimit: 78))
}

@Test func parsesVersion0100NativeStatusWithColor() {
    let text = """
    \u{1B}[1mCharging status:\u{1B}[0m
      Control mode: \u{1B}[1mnative macOS charge limit\u{1B}[0m
      Charge limit configured: ✔
    Battery configuration:
      Upper limit: \u{1B}[1m55%\u{1B}[0m
      No-drain (powerd): disabled
    Hardware compatibility:
      Charge control mode: native
    """
    #expect(BattStatus.parse(text) == BattStatus(controlMode: .native, upperLimit: 55))
}

@Test func parsesAdapterLegacyAndDisabledStatus() {
    let adapter = "  Control mode: adapter (wall power)\n  Upper limit: 60%\n  Lower limit: 58%"
    #expect(BattStatus.parse(adapter) == BattStatus(controlMode: .adapter, upperLimit: 60, lowerLimit: 58))

    let legacy = "  Allow charging: ✔ (refreshes can take up to 2 minutes)\n  Charge limit: 100% (batt disabled)"
    #expect(BattStatus.parse(legacy) == BattStatus(controlMode: .legacy, upperLimit: 100))
}

@Test(arguments: ["", "garbage", "Upper limit: %", "Upper limit: many", "Upper limit: 999%", "Control mode:"])
func unparseableStatusDoesNotCrash(text: String) {
    let status = BattStatus.parse(text)
    #expect(status.upperLimit == nil)
    #expect(status.lowerLimit == nil)
    #expect(status.controlMode == .unknown(""))
}

@Test func keepsUnrecognizedControlMode() {
    #expect(BattStatus.parse("  Control mode: unsupported").controlMode == .unknown("unsupported"))
}
