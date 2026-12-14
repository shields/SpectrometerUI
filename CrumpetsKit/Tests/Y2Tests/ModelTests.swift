import Testing
@testable import Y2

extension SerializedTests {
struct ModelTests {
    @Test func criSampleNamesCoverR1ToR14() {
        #expect(CriSample.names.count == 14)
        #expect(CriSample(number: 9, r: 0, color: RGB(red: 0, green: 0, blue: 0)).name == "strong red")
    }
}
}
