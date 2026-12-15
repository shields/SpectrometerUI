// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Testing

@testable import Y2

extension SerializedTests {
struct SignificantTests {
    @Test(arguments: [
        (1234.0, "1230"), (112.5, "113"), (1225.0, "1230"), (-112.5, "-113"), (12.345, "12.3"), (0.0012345, "0.00123"),
        (0.0, "0"), (-0.0, "0"), (100.0, "100"),
        (1.0, "1.00"), (12.0, "12.0"), (1.5, "1.50"), (0.5, "0.500"), (3.2, "3.20"), (999.5, "1000"),
        (999.6, "1000"), (9.996, "10.0"), (0.09996, "0.100"), (-12.345, "-12.3"), (123456.0, "123000"),
        (1e-7, "0.000000100"), (1.2e9, "1200000000"), (7.12, "7.12"), (2.66, "2.66"),
    ])
    func roundsToThreeSignificantDigits(value: Double, text: String) {
        #expect(significant(value) == text)
    }

    @Test func honorsTheDigitCount() {
        #expect(significant(12.345, 2) == "12")
        #expect(significant(0.125, 2) == "0.13")
        #expect(significant(12.345, 5) == "12.345")
        #expect(significant(12.3, 5) == "12.300")
        #expect(significant(0.00012345, 1) == "0.0001")
    }

    @Test func printsNonFiniteValuesAsWords() {
        #expect(significant(.nan) == "nan")
        #expect(significant(.infinity) == "inf")
        #expect(significant(-.infinity) == "-inf")
    }
}
}
