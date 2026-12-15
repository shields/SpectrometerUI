# Y2 wire codec: clean-room record

Seven functions that encode and decode Y2 frames were written in a clean room on 2026-12-14, so that they carry no expression from Torch-Bearer-Tools:

- `Wire.checksum`, `Wire.buildMessage` and `Wire.decodeSpectrum` in `CrumpetsKit/Sources/Y2/Protocol/Wire.swift`
- `response`, `measurementKeys` and `measurement` in `CrumpetsKit/Tests/Y2Tests/ProtocolSupport.swift`
- `CaptureSupport.frame` in `CrumpetsKit/Tests/Y2Tests/CaptureSupport.swift`

The versions they replaced were ported from upstream SpectrometerUI's `TorchBearerWorker.cpp`, whose spectrum decoding follows `interface/protocol.py` of [Torch-Bearer-Tools](https://github.com/ZoidTechnology/Torch-Bearer-Tools), which is licensed under GPL-3.0, nearly expression for expression. Crumpets is licensed under BSD-3-Clause. Commits before the one that added this record still contain the ported versions.

## Process

Each step was a separate Claude agent session that shared no context with the others.

1. **Specification.** An agent that read Torch-Bearer-Tools' `protocol.py`, upstream's `TorchBearerWorker.cpp` and the ported Swift wrote the specification below. It describes byte layouts, the decoding masks as mathematical definitions with neutral symbols, each function's behaviour contract, and test vectors. It contains no function bodies; its only Swift is the interface it fixes (the seven signatures, the existing types, helpers and test globals it names, and the error text) and a few expressions that pin down comparisons and conversions.
2. **Audit.** A second agent compared the specification with those sources, found nothing else carried over (no code, internal names, comments or statement order), and recomputed the masks and decoded samples from the specification alone.
3. **Implementation.** A third agent received only the specification and a copy of the source tree with no git history, in which the seven functions were stubs. It was told not to read the repository, use git or use the network, and its tool log shows it read only the specification and the stubbed files. It implemented the functions and ran the full test suite.
4. **Comparison.** A fourth agent compared the result with Torch-Bearer-Tools, upstream and the ported Swift. The local names and the decomposition of the masks into 16-bit words are new. Besides what the specification fixes, what remains in common is forced by the protocol: the frame layout, the byte-sum checksum (`Wire.checksum` came out identical to the version it replaced), the exponent mask 0x2290 and the split of the samples into two halves.

The doc comments on `decodeSpectrum`, `response`, `measurement` and `CaptureSupport.frame` were then restored from the ported versions. They are Michael Shields's descriptions of the functions' behaviour, not text from Torch-Bearer-Tools or upstream.

A code review then found that `CaptureSupport.frame` trapped on frames of 65,536 bytes or more. An agent that read only the specification and the current tree, without git history or the network, fixed it and added tests: the remaining `buildMessage` vectors, `CaptureSupport.frame` against `measurement`, and decoding at a second header whose expected values it computed from the specification. It also applied the review's corrections to the doc comments on `decodeSpectrum` and `CaptureSupport.frame`.

Finally, the replaced `Wire.swift` was compiled from git and run only as a black box, its source unread, beside the new one on the same 30,000 generated inputs: payloads of every length class and of odd length, with matching and mismatched device ranges; 5,000 full 661-sample frames with random header bytes and realistic exposure times; `buildMessage` with payloads of up to 70,000 bytes; and `checksum`. Every output was identical bit for bit, so the new functions decode every header, including payload bytes 17 and 18, exactly as the replaced ones did.

## Specification

Two points in the specification are incomplete. Section 4.3 defines the masks from bits 0 to 47 of I and says nothing of bits 48 to 63, payload bytes 17 and 18; `decodeSpectrum` ignores them, as the replaced version did, and no frame from a device has been checked to show whether that is right. Section 5.3's decoding property holds only for a count of at least 1, since a count of 0 gives a 19-byte payload, which section 4.2 decodes to nil.

The specification as the implementing agent received it:

## Functional specification: Y2 wire helpers and test frame builders

Seven functions are to be implemented. Their signatures are an interface contract and must not change. All integers are unsigned unless stated. "LE" is little-endian, "BE" big-endian. Symbols: ⊕ is bitwise XOR, ≫ is logical right shift, low₁₆(x) is the low 16 bits of x, swap₁₆(x) exchanges the two bytes of a 16-bit value.

### 1. Frame layout (both directions)

| Offset | Width | Meaning |
|---|---|---|
| 0 | 1 | Start byte 0xCC |
| 1 | 1 | Direction: 0x01 host-to-device command, 0x81 device-to-host response |
| 2 | 3 | Total frame length L in bytes, LE, covering every field in this table (so L = 9 + payload size) |
| 5 | 1 | Message type |
| 6 | L - 9 | Payload |
| L - 3 | 1 | Checksum: the sum of bytes 0 .. L-4, modulo 256 |
| L - 2 | 2 | Terminator 0x0D 0x0A |

Message type codes: STOP 0x04, GET_DEVICE_ID 0x08, SET_EXPOSURE_MODE 0x0A, GET_EXPOSURE_MODE 0x0B, SET_EXPOSURE 0x0C, GET_EXPOSURE 0x0D, GET_RANGE 0x0F, GET_DATA 0x33.

### 2. `Wire.checksum(_ bytes: some Sequence<UInt8>) -> UInt8`

Returns the sum of all elements modulo 256 (wrapping addition, never traps). An empty sequence yields 0. Used by the engine to verify received frames (over bytes 0 .. L-4) and by test helpers to build frames.

### 3. `Wire.buildMessage(_ type: UInt8, _ data: [UInt8] = []) -> [UInt8]`

Returns a host-to-device frame (direction byte 0x01) per section 1 with the given type and payload `data`. L = 9 + data.count, encoded in 3 bytes LE (only the low 24 bits are encoded; no trap for any size). The checksum covers all bytes before it. The default empty `data` gives a 9-byte frame. The function is pure and never throws.

Vectors (type, data -> frame):
- 0x08, [18] -> `CC 01 0A 00 00 08 18 F7 0D 0A`
- 0x04, [] -> `CC 01 09 00 00 04 DA 0D 0A`
- 0x0D, [01 02 03 04] -> `CC 01 0D 00 00 0D 01 02 03 04 F1 0D 0A`
- 0x0C, [80 84 1E 00] -> `CC 01 0D 00 00 0C 80 84 1E 00 08 0D 0A`
- 0x33 with 300 zero bytes: the first six bytes are `CC 01 35 01 00 33` (L = 309 = 0x135).

### 4. `Wire.decodeSpectrum(_ data: [UInt8], minNm: Double, maxNm: Double) throws -> Spectrum?`

`data` is the payload of a GET_DATA response (frame bytes 6 ..< L-3). `Spectrum` is the existing struct `Wire.Spectrum` (nested in `Wire`) `{ exposureStatus: UInt8, exposureTime: Float, samples: [Sample] }`; `Sample(wavelength:irradiance:)` (both Double) is defined in Model.swift. `ProtocolError` and its `.read(reason:)` factory already exist in Wire.swift and are reused. The little-endian helpers `littleEndian`, `uint16LE`, `uint32LE` and `uint64LE` already exist in the `Wire` stub tree and may be used.

#### 4.1 Payload layout

| Offset | Width | Endianness | Meaning |
|---|---|---|---|
| 0 | 1 | - | Exposure status code (returned verbatim as `exposureStatus`; engine maps 0 normal, 1 over, 2 under, other unknown) |
| 1 | 4 | LE | Exposure time in microseconds, integer |
| 5 | 2 | BE | Obfuscated 16-bit field, value E (4.4) |
| 7 | 4 | LE | Identifier word S (32 bits) |
| 11 | 8 | LE | 64-bit word I |
| 19 | 2n | LE each | n obfuscated samples, one per wavelength, from `minNm` upward in 1 nm steps |

#### 4.2 Result and validation (checked in this order)

1. Not a spectrum: if `data.count` <= 19, or `data.count - 19` is odd, return `nil` (no throw). Thus sizes 19 and 20 give `nil`.
2. Let n = (data.count - 19) / 2. If `Double(n) != maxNm - minNm + 1`, throw `ProtocolError.read(reason: "Spectrum length differs from the reported wavelength range")`. The resulting error text is therefore `Unable to read from the device: Spectrum length differs from the reported wavelength range` (the factory adds the prefix). A test replay checks the text contains "Spectrum length". For example, 660 samples with range 340...1000 throws; 21 bytes (n = 1) with range 340...1000 throws.
3. Otherwise return a `Spectrum` with:
   - `exposureStatus` = byte 0.
   - `exposureTime` = (the integer at offset 1, converted to `Float`) divided by 1000, computed in single precision. Example: 30000 gives exactly 30.
   - `samples`: n entries; entry i (0-based) has `wavelength` = `minNm + Double(i)` and `irradiance` = `Double(Float(v_i) / P)`, where v_i is the de-obfuscated 16-bit value (4.3) and P is the normalisation divisor (4.4); the division is done in single precision and then widened.

The caller (Engine) treats `nil` as a malformed response ("Unexpected response type or payload length") and a thrown error as a read failure.

#### 4.3 De-obfuscation of sample values

Let T be the 32-bit IEEE 754 single-precision bit pattern of the `exposureTime` computed in 4.2 (not of the integer microsecond count). Split into 16-bit words: T = Tₕ·2¹⁶ + Tₗ, S = Sₕ·2¹⁶ + Sₗ, and I = I₂·2³² + I₁·2¹⁶ + I₀ with each Iₖ 16 bits. Two 16-bit masks are defined:

- M₁ = (Tₕ ⊕ swap₁₆(Tₕ)) ⊕ (Sₕ ⊕ Sₗ) ⊕ (I₀ ⊕ I₁)
- M₂ = (Tₗ ⊕ swap₁₆(Tₗ)) ⊕ Sₗ ⊕ I₂

For the reference constants of 4.5 these must evaluate to 0x3B6C and 0x3635. The de-obfuscated value is v_i = wᵢ ⊕ M₁ for the first half, i < ⌊n/2⌋ (integer division, so for n = 661 indices 0..329), and v_i = wᵢ ⊕ M₂ for i ≥ ⌊n/2⌋, where wᵢ is the 16-bit LE word at offset 19 + 2i.

#### 4.4 Normalisation divisor

Let e = E ⊕ 0x2290 (decimal 8848), taken as an unsigned 16-bit integer. The divisor P is the single-precision value nearest to the exact real number 10ᵉ (round to nearest, ties to even); computing 10ᵉ in double precision and converting to single precision satisfies this; when that value exceeds the single-precision range, P is +infinity (the irradiance is then 0, which is acceptable).

#### 4.5 Reference constants and the device-trace frame

The repository's test helpers use these constants: exposure 30 ms (T = 0x41F00000), S = 0x9D672401, I = 0x1234ABCD9876, E bytes `22 96` (E = 0x2296, so e = 6, P = 1e6). The masks derived from these are M₁ = 0x3B6C and M₂ = 0x3635 (the test `measurementKeysMatchTheDeviceTraces` asserts exactly these). The sources available hold no verbatim byte capture of a real device frame (the test named `measurementKeysMatchTheDeviceTraces` uses only the constants above), so no real frame is given; the synthetic frames below, built from those constants, are the complete vector set the tests exercise. The header in wire order is:

`00 | 30 75 00 00 | 22 96 | 01 24 67 9D | 76 98 CD AB 34 12 00 00`

Decoding vectors. With minNm 340, maxNm 343 and payload = header + the four words (LE bytes) `84 38 | 85 38 | DF 35 | DE 35`: the masks give v = 1000, 1001, 1002, 1003; `exposureStatus` 0, `exposureTime` 30, wavelengths 340, 341, 342, 343, irradiances (Double of a Float result) 0.0010000000474974513, 0.0010010000551119447, 0.0010019999463111162, 0.0010029999539256096. In general, for a frame built by `measurement(first: f, count: 661)` and range 340...1000, every sample i must satisfy `irradiance == Double(Float(f + i) / 1e6)` exactly and `wavelength == Double(340 + i)`.

### 5. Test helpers in Tests/Y2Tests/ProtocolSupport.swift

#### 5.1 `func response(_ command: UInt8, _ payload: [UInt8]) -> [UInt8]`
Builds a device-to-host frame (direction byte 0x81) with the given type and payload per section 1; checksum computed with `Wire.checksum`. Examples: `response(0x0F, [54 01 E8 03])` -> `CC 81 0D 00 00 0F 54 01 E8 03 A9 0D 0A`.

#### 5.2 Globals and `func measurementKeys() -> (a: UInt16, b: UInt16)`
The globals keep these names and values: `measurementExposureBits = Float(30).bitPattern`, `measurementSerial: UInt32 = 0x9d67_2401`, `measurementInfo: UInt64 = 0x1234_abcd_9876`. `measurementKeys()` returns (M₁, M₂) of section 4.3 computed from those globals: (0x3B6C, 0x3635).

#### 5.3 `func measurement(first: Int, count: Int) -> [UInt8]`
Returns a GET_DATA (0x33) response frame, via `response`, whose payload is the header of 4.5 (exposure 30000 µs, E bytes encode e = 6, the three globals' values: serial LE, info LE as 8 bytes) followed by `count` words: word i = (first + i) ⊕ (M₁ if i < ⌊count/2⌋ else M₂), LE. Precondition: first + i lies in 0...65535 for every i (callers never violate this; the behaviour outside that range is unspecified, and the current helpers trap). Property: `decodeSpectrum` of the payload (frame bytes 6 ..< size-3) with range 340...(340 + count - 1) yields irradiance `Double(Float(first + i) / 1e6)` at index i, exposureTime 30, status 0. Frame size is 9 + 19 + 2·count: 1350 bytes for 661 samples, 1348 for 660, 28 for 0. `count` = 0 must not crash (28-byte frame `CC 81 1C 00 00 33` + header + `EE 0D 0A`).

Exact outputs:
- first 0, count 4 (36 bytes): `CC 81 24 00 00 33 00 30 75 00 00 22 96 01 24 67 9D 76 98 CD AB 34 12 00 00 6C 3B 6D 3B 37 36 36 36 1E 0D 0A`
- first 1000, count 4: `CC 81 24 00 00 33 00 30 75 00 00 22 96 01 24 67 9D 76 98 CD AB 34 12 00 00 84 38 85 38 DF 35 DE 35 96 0D 0A`
- first 1000, count 5 (38 bytes; the split is at index 2): `CC 81 26 00 00 33 00 30 75 00 00 22 96 01 24 67 9D 76 98 CD AB 34 12 00 00 84 38 85 38 DF 35 DE 35 D9 35 A6 0D 0A`

### 6. `CaptureSupport.frame(first: Int, count: Int = 661) -> [UInt8]` (Tests/Y2Tests/CaptureSupport.swift)

Builds the same 0x33 response frame as `measurement(first:count:)`, but with the masks fixed as literals 0x3B6C and 0x3635 and the header bytes fixed as literals (no use of globals or `Wire`; the checksum is a plain wrapping sum). The output must be byte-identical to `measurement(first:count:)` for every input; the capture tests compare the saved device-frame file with `Data(CaptureSupport.frame(first: 1000))`. The first half is indices below ⌊count/2⌋. The default count 661 gives 1350 bytes; the sample wavelengths the tests pair it with run from 340 nm.

Exact outputs equal the three vectors in 5.3 (first 0 count 4; first 1000 count 4; first 1000 count 5). One more: first 5, count 1 (30 bytes): `CC 81 1E 00 00 33 00 30 75 00 00 22 96 01 24 67 9D 76 98 CD AB 34 12 00 00 30 36 56 0D 0A` (the single sample is in the second half because ⌊1/2⌋ = 0, so M₂ is used).

### 7. How the vectors were computed

The existing Swift helper and Wire implementations were compiled standalone and run for all frame vectors, and an independent Python calculation using only the mask definitions of 4.3 was run; both agree byte for byte, including `measurement == CaptureSupport.frame` for counts 4, 5 and 661 and the masks 0x3B6C / 0x3635 that the repository's existing test asserts. Irradiance decimals come from single-precision division widened to double.
