// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

public enum Capture {
    /// Writes report.html, measurement.json, spectrum.spdx and device-frame.bin into a new
    /// subdirectory of `directory`/Captures, named after the capture time, and returns it. The files
    /// are written to a hidden staging folder first and published with one rename, so a capture is
    /// either complete or absent. Throws Y2Error on any failure.
    public static func save(_ reading: Reading, to directory: URL) throws -> URL {
        let samples = reading.samples
        guard let first = samples.first, let last = samples.last else {
            throw Y2Error("Only a live reading from a Y2 spectrometer can be saved as a capture")
        }
        guard samples.allSatisfy({ $0.wavelength.isFinite && $0.irradiance.isFinite }) else {
            throw Y2Error("The reading has a sample that is not a finite number")
        }
        let fileManager = FileManager.default
        let captures = directory.appending(path: "Captures", directoryHint: .isDirectory)
        do {
            try fileManager.createDirectory(at: captures, withIntermediateDirectories: true)
        } catch {
            throw Y2Error("Unable to create the Captures folder")
        }

        var template = Array(captures.appending(path: ".capture-XXXXXX").path.utf8CString)
        guard mkdtemp(&template) != nil else {
            throw Y2Error(String(cString: strerror(errno)))
        }
        let staging = URL(
            fileURLWithPath: String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self),
            isDirectory: true)
        var published = false
        defer {
            if !published {
                try? fileManager.removeItem(at: staging)
            }
        }

        var points = ""
        let peak = samples.map(\.irradiance).max()!
        let range = last.wavelength - first.wavelength
        for sample in samples {
            let x = range > 0 ? 5 + 590 * (sample.wavelength - first.wavelength) / range : 5
            let y = peak > 0 ? 145 - 140 * sample.irradiance / peak : 145
            points += CaptureFormat.fixed(x, 3) + "," + CaptureFormat.fixed(y, 3) + " "
        }
        try write(Data(spectralDocument(reading).utf8), "spectrum.spdx", in: staging)
        if !reading.raw.frame.isEmpty {
            try write(Data(reading.raw.frame), "device-frame.bin", in: staging)
        }
        try write(Data(measurementJSON(reading).utf8), "measurement.json", in: staging)
        try write(Data(CaptureReport.html(reading, spectrumPoints: points, peak: peak).utf8), "report.html", in: staging)

        let name = CaptureFormat.folderStamp(reading.capturedAt) + "-"
            + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(8)
        guard chmod(staging.path, 0o755) == 0 else {
            throw Y2Error("Unable to set the capture folder's permissions")
        }
        let destination = captures.appending(path: name, directoryHint: .isDirectory)
        let source = staging.path
        let target = destination.path
        if renamex_np(source, target, UInt32(RENAME_EXCL)) != 0 {
            // A volume format without an exclusive rename, such as exFAT or SMB, reports ENOTSUP.
            let code = errno
            var existing = stat()
            guard code == ENOTSUP, lstat(target, &existing) != 0, rename(source, target) == 0 else {
                throw Y2Error("Unable to publish the finished capture")
            }
        }
        published = true
        return destination
    }

    private static func write(_ bytes: Data, _ name: String, in directory: URL) throws {
        do {
            try bytes.write(to: directory.appending(path: name), options: .withoutOverwriting)
        } catch {
            throw Y2Error("\(name): \(error.localizedDescription)")
        }
    }

    /// The spectrum as an ANSI/IES TM-27-20 SPDX document of spectral irradiance in W/(m2 nm).
    private static func spectralDocument(_ reading: Reading) -> String {
        let exposure = reading.exposure
        var exposureParts = [String]()
        if exposure.milliseconds > 0 && exposure.milliseconds.isFinite {
            exposureParts.append(exposure.timeText)
        }
        let mode = CaptureReport.exposureModeName(exposure.mode)
        if !mode.isEmpty {
            exposureParts.append(mode)
        }
        exposureParts.append("status " + CaptureReport.exposureStatusName(exposure.status))
        let comments = "Exposure: " + exposureParts.joined(separator: ", ") + "."
        var xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <IESTM2714 xmlns="http://www.ies.org/iestm2714" version="1.0">
                <Header>
                    <Description>Spectral irradiance measured with a Torch Bearer Y2 spectrometer</Description>
                    <DocumentCreator>Crumpets</DocumentCreator>
                    <MeasurementEquipment>Torch Bearer Y2 spectrometer, device ID \(CaptureFormat.xmlEscaped(reading.device))</MeasurementEquipment>
                    <DocumentCreationDate>\(CaptureFormat.isoSeconds(reading.capturedAt))</DocumentCreationDate>
                    <Comments>\(CaptureFormat.xmlEscaped(comments))</Comments>
                </Header>
                <SpectralDistribution>
                    <SpectralQuantity>irradiance</SpectralQuantity>

            """
        for sample in reading.samples {
            xml += "        <SpectralData wavelength=\"\(CaptureFormat.decimal(sample.wavelength))\">"
                + CaptureFormat.decimal(sample.irradiance) + "</SpectralData>\n"
        }
        return xml + "    </SpectralDistribution>\n</IESTM2714>\n"
    }

    private static func measurementJSON(_ reading: Reading) -> String {
        let samples = reading.samples
        let exposure = reading.exposure
        var metadata: [String: CaptureJSON] = [
            "device": .string(reading.device),
            "measured_at_utc": .string(CaptureFormat.iso(reading.capturedAt)),
            "exposure_ms": exposure.milliseconds > 0 ? .number((exposure.milliseconds * 1000).rounded() / 1000) : .null,
            "exposure_mode": .string(CaptureReport.exposureModeName(exposure.mode)),
            "exposure_status": .string(CaptureReport.exposureStatusName(exposure.status)),
            "samples": .integer(samples.count),
            "first_nm": .number(samples.first!.wavelength),
            "last_nm": .number(samples.last!.wavelength),
        ]

        var statuses: (tm30: String, metrics: String) = ("ok", "ok")
        if case .unavailable = reading.tm30 {
            statuses.tm30 = Analyzer.statusNames(of: reading.raw).tm30
        }
        if case .unavailable = reading.metrics {
            statuses.metrics = Analyzer.statusNames(of: reading.raw).metrics
        }

        var tm30: [String: CaptureJSON] = ["status": .string(statuses.tm30)]
        if case .available(let report) = reading.tm30 {
            tm30["rf"] = .number(report.rf)
            tm30["rg"] = .number(report.rg)
            tm30["cct"] = .number(report.cct)
            tm30["duv"] = .number(report.duv)
            tm30["cri_ra"] = .number(report.ra)
            tm30["cri_r"] = .array(report.cri.map { .number($0.r) })
            tm30["edition"] = .string("ANSI/IES TM-30-24")
            tm30["rf_h"] = .array(report.hues.map { .number($0.rf) })
            tm30["rcs_h"] = .array(report.hues.map { .number($0.rcs) })
            tm30["rhs_h"] = .array(report.hues.map { .number($0.rhs) })
            tm30["bin_sample_count"] = .array(report.hues.map { .integer($0.count) })
            tm30["rf_ces"] = .array(report.samples.map { .number($0.rf) })
            tm30["cvg_reference"] = .array(report.hues.map { .array([.number($0.reference.x), .number($0.reference.y)]) })
            tm30["cvg_test"] = .array(report.hues.map { .array([.number($0.test.x), .number($0.test.y)]) })
            let intent = report.designIntent
            tm30["design_intent"] = .object([
                "preference": intent.preference.map { .integer($0) } ?? .null,
                "vividness": intent.vividness.map { .integer($0) } ?? .null,
                "fidelity": intent.fidelity.map { .integer($0) } ?? .null,
                "code": .string(intent.code),
            ])
        }
        metadata["tm30"] = .object(tm30)

        var light: [String: CaptureJSON] = ["status": .string(statuses.metrics)]
        if case .available(let metrics) = reading.metrics {
            light["first_nm"] = .number(metrics.minNm)
            light["last_nm"] = .number(metrics.maxNm)
            light["covers_380_780_nm"] = .bool(metrics.coversVisible)
            light["illuminance_lx"] = metrics.illuminance.map { .number($0) } ?? .null
            light["irradiance_W_m-2"] = .number(metrics.irradiance)
            light["x"] = metrics.x.map { .number($0) } ?? .null
            light["y"] = metrics.y.map { .number($0) } ?? .null
            light["u_prime"] = metrics.u.map { .number($0) } ?? .null
            light["v_prime"] = metrics.v.map { .number($0) } ?? .null
            light["cct_K"] = metrics.cct.map { .number($0) } ?? .null
            light["duv"] = metrics.cct != nil ? .number(metrics.duv ?? 0) : .null
            light["peak_nm"] = .number(metrics.peakWavelength)
            light["dominant_nm"] = metrics.dominantWavelength.map { .number($0) } ?? .null
            light["sp_ratio"] = metrics.spRatio.map { .number($0) } ?? .null
            light["s_cone_edi_lx"] = metrics.sConeEdi.map { .number($0) } ?? .null
            light["m_cone_edi_lx"] = metrics.mConeEdi.map { .number($0) } ?? .null
            light["l_cone_edi_lx"] = metrics.lConeEdi.map { .number($0) } ?? .null
            light["rhodopic_edi_lx"] = metrics.rhodopicEdi.map { .number($0) } ?? .null
            light["melanopic_edi_lx"] = metrics.melanopicEdi.map { .number($0) } ?? .null
            light["melanopic_der"] = metrics.melanopicDer.map { .number($0) } ?? .null
            light["par_W_m-2"] = metrics.par.map { .number($0) } ?? .null
            light["ppfd_umol_m-2_s-1"] = metrics.ppfd.map { .number($0) } ?? .null
            light["blue_photon_flux_umol_m-2_s-1"] = metrics.blueFlux.map { .number($0) } ?? .null
            light["green_photon_flux_umol_m-2_s-1"] = metrics.greenFlux.map { .number($0) } ?? .null
            light["red_photon_flux_umol_m-2_s-1"] = metrics.redFlux.map { .number($0) } ?? .null
            light["far_red_photon_flux_umol_m-2_s-1"] = metrics.farRedFlux.map { .number($0) } ?? .null
        }
        metadata["metrics"] = .object(light)
        return CaptureJSON.object(metadata).serialized()
    }
}
