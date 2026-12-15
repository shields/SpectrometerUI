// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Testing
@testable import Y2

extension SerializedTests {
struct ModelTests {
    @Test func criSampleNamesCoverR1ToR14() {
        #expect(CriSample.names.count == 14)
        #expect(CriSample(number: 9, r: 0, color: RGB(red: 0, green: 0, blue: 0)).name == "strong red")
    }

    @Test(arguments: [
        (0.0, "—"), (-1.0, "—"), (.nan, "—"), (.infinity, "—"), (0.4, "<1 ms"), (0.5, "1 ms"), (12.4, "12 ms"), (12.5, "13 ms"),
        (299.96, "300 ms"), (1500.2, "1500 ms"),
    ])
    func exposureTimeIsInWholeMilliseconds(milliseconds: Double, text: String) {
        #expect(Exposure(milliseconds: milliseconds, mode: .automatic, status: .normal).timeText == text)
    }
}
}
