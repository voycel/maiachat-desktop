import Darwin
import Foundation
import os

/// Parsed per-part geometric diagnostics returned by `sculta eval --json`.
public struct ScultaPartStats: Codable, Equatable, Sendable {
    public let name: String
    public let verts: Int
    public let faces: Int
    public let tris: Int
    public let watertight: Bool
    public let nonManifoldEdges: Int
    public let nonManifoldVerts: Int
    public let boundaryEdges: Int
    public let degenerateFaces: Int
    public let bboxMin: [Double]
    public let bboxMax: [Double]
    public let size: [Double]

    public var nonManifoldTotal: Int { nonManifoldEdges + nonManifoldVerts }

    public init(
        name: String,
        verts: Int,
        faces: Int,
        tris: Int,
        watertight: Bool,
        nonManifoldEdges: Int,
        nonManifoldVerts: Int,
        boundaryEdges: Int,
        degenerateFaces: Int,
        bboxMin: [Double],
        bboxMax: [Double],
        size: [Double]
    ) {
        self.name = name
        self.verts = verts
        self.faces = faces
        self.tris = tris
        self.watertight = watertight
        self.nonManifoldEdges = nonManifoldEdges
        self.nonManifoldVerts = nonManifoldVerts
        self.boundaryEdges = boundaryEdges
        self.degenerateFaces = degenerateFaces
        self.bboxMin = bboxMin
        self.bboxMax = bboxMax
        self.size = size
    }
}

/// Aggregated geometry & contact-graph diagnostics parsed from `sculta eval --scene --strict --critique --json`.
public struct ScultaEvalSummary: Equatable, Sendable {
    public let ok: Bool
    public let elapsedMs: Double
    public let parts: [ScultaPartStats]
    public let totalVerts: Int
    public let totalFaces: Int
    public let totalTris: Int
    public let allWatertight: Bool
    public let totalNonManifold: Int
    public let bboxMin: [Double]?
    public let bboxMax: [Double]?
    public let lintClean: Bool
    public let lintFindings: [String]
    public let lintContactsText: String
    public let rawText: String
    public let errorMessage: String?

    public init(
        ok: Bool,
        elapsedMs: Double,
        parts: [ScultaPartStats],
        totalVerts: Int,
        totalFaces: Int,
        totalTris: Int,
        allWatertight: Bool,
        totalNonManifold: Int,
        bboxMin: [Double]?,
        bboxMax: [Double]?,
        lintClean: Bool,
        lintFindings: [String],
        lintContactsText: String,
        rawText: String,
        errorMessage: String? = nil
    ) {
        self.ok = ok
        self.elapsedMs = elapsedMs
        self.parts = parts
        self.totalVerts = totalVerts
        self.totalFaces = totalFaces
        self.totalTris = totalTris
        self.allWatertight = allWatertight
        self.totalNonManifold = totalNonManifold
        self.bboxMin = bboxMin
        self.bboxMax = bboxMax
        self.lintClean = lintClean
        self.lintFindings = lintFindings
        self.lintContactsText = lintContactsText
        self.rawText = rawText
        self.errorMessage = errorMessage
    }
}

/// External subprocess bridge to the isolated GPL-3.0 `sculta-3d` CLI installed under `~/.maiachat/tools/sculta/`.
/// MaiaChat never links or embeds GPL-3.0 source code; it strictly invokes the standalone CLI binary out-of-process.
public enum ScultaToolBridge: Sendable {
    public static let defaultInstallRoot: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".maiachat/tools/sculta", directoryHint: .isDirectory)
    }()

    public static let installHint =
        "Install isolated Sculta runtime: mkdir -p ~/.maiachat/tools/sculta && npm install --prefix ~/.maiachat/tools/sculta sculta-3d@0.4.6"

    /// Auto-detects the `node` runtime binary across common Apple Silicon, Homebrew, user-local, and PATH locations.
    public static func detectNodeExecutable(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates: [String] = [
            "\(home)/.local/bin/node",
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "/usr/bin/node",
            "\(home)/.volta/bin/node",
            "\(home)/.asdf/shims/node",
        ]
        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append(String(dir) + "/node")
            }
        }
        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// Auto-detects the external `sculta` CLI script/binary under `~/.maiachat/tools/sculta/` or PATH.
    public static func detectScultaExecutable(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates: [String] = [
            "\(home)/.maiachat/tools/sculta/node_modules/.bin/sculta",
            "\(home)/.maiachat/tools/sculta/node_modules/sculta-3d/bin/sculta.mjs",
            "\(home)/.local/bin/sculta",
            "/opt/homebrew/bin/sculta",
            "/usr/local/bin/sculta",
        ]
        if let pathEnv = environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                candidates.append(String(dir) + "/sculta")
            }
        }
        var seen = Set<String>()
        for path in candidates where seen.insert(path).inserted {
            if fm.fileExists(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// OpenAI / Anthropic tool declaration for `sculta_3d`.
    public static var toolDefinition: LocalToolDefinition {
        LocalToolDefinition(
            name: "sculta_3d",
            description: "External headless 3D polyhedral modeling tool (Sculta-Pipe DSL). Actions: 'spec' (DSL grammar & topic docs), 'eval' (compile .sculta with --scene --strict --critique, export .glb + .obj, render quad & iso PNGs, return V/F/WT/NM/bbox/parts & contact lint), 'lint' (manifold + assembly contact-graph diagnostics JSON), 'render' (render studio PNG from quad|iso|front|right|back|left|top).",
            parametersJSON: #"{"type":"object","properties":{"action":{"type":"string","enum":["spec","eval","lint","render"],"description":"Operation to perform"},"path":{"type":"string","description":"Workspace-relative path to a .sculta file (required for eval, lint, render unless script is provided)"},"script":{"type":"string","description":"Optional inline Sculta-Pipe source written to path before running"},"topic":{"type":"string","enum":["deform","curves","uv","remesh","scene"],"description":"Optional topic for action='spec'"},"out_glb":{"type":"string","description":"Optional workspace-relative .glb output path for eval (defaults to <stem>.glb)"},"out_obj":{"type":"string","description":"Optional workspace-relative .obj output path for eval (defaults to <stem>.obj)"},"render_quad":{"type":"string","description":"Optional workspace-relative quad PNG output path for eval (defaults to <stem>_quad.png)"},"render_iso":{"type":"string","description":"Optional workspace-relative iso PNG output path for eval (defaults to <stem>_iso.png)"},"out_png":{"type":"string","description":"Optional workspace-relative PNG output path for render"},"view":{"type":"string","enum":["quad","iso","front","right","back","left","top"],"description":"Camera view for render (default: quad)"},"size":{"type":"integer","description":"Render PNG resolution in pixels (default: 768)"},"unit":{"type":"string","enum":["m","cm","mm","um","in","ft"],"description":"Model unit (default: m)"},"strict":{"type":"boolean","description":"Enforce watertight manifold geometry (default: true)"},"critique":{"type":"boolean","description":"Run craftsmanship lint & contact checks on eval (default: true)"},"skip_renders":{"type":"boolean","description":"Skip PNG renders during quick eval iterations (default: false)"}},"required":["action"]}"#
        )
    }

    /// Executes a `sculta_3d` tool call strictly confined to `workspaceURL`.
    public static func execute(
        arguments args: [String: Any],
        workspaceURL: URL,
        allowedWritePaths: Set<String>? = nil
    ) async -> (output: String, isError: Bool) {
        let action = ((args["action"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard !action.isEmpty else {
            return ("Missing required argument: action (spec | eval | lint | render).", true)
        }

        guard let nodeURL = detectNodeExecutable() else {
            return ("Node.js runtime not found. Checked ~/.local/bin/node, /opt/homebrew/bin/node, /usr/local/bin/node, and PATH.", true)
        }
        guard let scultaURL = detectScultaExecutable() else {
            return ("Sculta CLI not found at ~/.maiachat/tools/sculta/node_modules/.bin/sculta.\n\(installHint)", true)
        }

        switch action {
        case "spec":
            var cliArgs = ["spec"]
            if let topic = (args["topic"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty {
                cliArgs += ["--topic", topic]
            }
            let (exitCode, stdout, stderr) = await runSculta(
                nodeURL: nodeURL,
                scultaURL: scultaURL,
                arguments: cliArgs,
                workingDirectory: workspaceURL,
                timeoutSeconds: 30
            )
            let combined = combinedOutput(stdout: stdout, stderr: stderr)
            return (String(combined.prefix(20_000)), exitCode != 0)

        case "lint":
            guard let resolved = resolveScriptInput(args: args, workspaceURL: workspaceURL, allowedWritePaths: allowedWritePaths) else {
                return ("Missing or unsafe .sculta path for lint. Provide a workspace-relative 'path'.", true)
            }
            if let err = resolved.error { return (err, true) }
            let scriptURL = resolved.url!
            let strict = (args["strict"] as? Bool) ?? true
            let unit = sanitizedUnit(args["unit"] as? String)
            var cliArgs = ["lint", "--json", "--unit", unit]
            cliArgs.append(strict ? "--strict" : "--no-strict")
            cliArgs.append(scriptURL.path)

            let (exitCode, stdout, stderr) = await runSculta(
                nodeURL: nodeURL,
                scultaURL: scultaURL,
                arguments: cliArgs,
                workingDirectory: workspaceURL,
                timeoutSeconds: 60
            )
            let formatted = formatLintResponse(stdout: stdout, stderr: stderr, exitCode: exitCode, scriptRelativePath: resolved.relativePath)
            let lintFailed = exitCode != 0 || formatted.contains("ERROR:")
            return (formatted, lintFailed)

        case "render":
            guard let resolved = resolveScriptInput(args: args, workspaceURL: workspaceURL, allowedWritePaths: allowedWritePaths) else {
                return ("Missing or unsafe .sculta path for render. Provide a workspace-relative 'path'.", true)
            }
            if let err = resolved.error { return (err, true) }
            let scriptURL = resolved.url!
            let view = sanitizedView(args["view"] as? String)
            let size = min(2048, max(256, (args["size"] as? Int) ?? 768))

            let defaultOutRel = stemPath(for: resolved.relativePath) + "_\(view).png"
            let outRel = nonEmpty(args["out_png"] as? String) ?? defaultOutRel
            guard let outURL = resolveWritablePath(outRel, workspaceURL: workspaceURL, allowedWritePaths: allowedWritePaths) else {
                return ("Refused to write render PNG outside allowed workspace paths: \(outRel)", true)
            }
            try? FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            let cliArgs = [
                "render",
                "--scene",
                "--view", view,
                "--size", String(size),
                "--out", outURL.path,
                scriptURL.path,
            ]
            let (exitCode, stdout, stderr) = await runSculta(
                nodeURL: nodeURL,
                scultaURL: scultaURL,
                arguments: cliArgs,
                workingDirectory: workspaceURL,
                timeoutSeconds: 60
            )
            if exitCode != 0 {
                return ("sculta render failed (exit \(exitCode)):\n\(combinedOutput(stdout: stdout, stderr: stderr))", true)
            }
            let fileBytes = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int) ?? 0
            return ("RENDERED_PNG: \(outRel) (\(view), \(size)px, \(fileBytes) bytes)", false)

        case "eval":
            guard let resolved = resolveScriptInput(args: args, workspaceURL: workspaceURL, allowedWritePaths: allowedWritePaths) else {
                return ("Missing or unsafe .sculta path for eval. Provide a workspace-relative 'path' (and optional 'script').", true)
            }
            if let err = resolved.error { return (err, true) }
            let scriptURL = resolved.url!
            let stem = stemPath(for: resolved.relativePath)

            let outGLBRel = nonEmpty(args["out_glb"] as? String) ?? (stem + ".glb")
            let outOBJRel = nonEmpty(args["out_obj"] as? String) ?? (stem + ".obj")
            let quadPNGRel = nonEmpty(args["render_quad"] as? String) ?? (stem + "_quad.png")
            let isoPNGRel = nonEmpty(args["render_iso"] as? String) ?? (stem + "_iso.png")

            guard let outGLBURL = resolveWritablePath(outGLBRel, workspaceURL: workspaceURL, allowedWritePaths: allowedWritePaths),
                  let outOBJURL = resolveWritablePath(outOBJRel, workspaceURL: workspaceURL, allowedWritePaths: allowedWritePaths),
                  let quadPNGURL = resolveWritablePath(quadPNGRel, workspaceURL: workspaceURL, allowedWritePaths: allowedWritePaths),
                  let isoPNGURL = resolveWritablePath(isoPNGRel, workspaceURL: workspaceURL, allowedWritePaths: allowedWritePaths) else {
                return ("Refused to write Sculta export artifacts outside allowed workspace paths.", true)
            }

            for url in [outGLBURL, outOBJURL, quadPNGURL, isoPNGURL] {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            }

            let strict = (args["strict"] as? Bool) ?? true
            let critique = (args["critique"] as? Bool) ?? true
            let skipRenders = (args["skip_renders"] as? Bool) ?? false
            let unit = sanitizedUnit(args["unit"] as? String)
            let size = min(2048, max(256, (args["size"] as? Int) ?? 768))

            // 1. Primary eval: --scene --strict/--no-strict --critique --json --out .glb (+ quad render)
            var glbArgs = ["eval", "--scene", "--json", "--unit", unit]
            glbArgs.append(strict ? "--strict" : "--no-strict")
            if critique { glbArgs.append("--critique") }
            glbArgs += ["--out", outGLBURL.path]
            if !skipRenders {
                glbArgs += ["--render", quadPNGURL.path, "--view", "quad", "--size", String(size)]
            }
            glbArgs.append(scriptURL.path)

            let (glbExit, glbStdout, glbStderr) = await runSculta(
                nodeURL: nodeURL,
                scultaURL: scultaURL,
                arguments: glbArgs,
                workingDirectory: workspaceURL,
                timeoutSeconds: 90
            )

            let parsedSummary = parseEvalJSON(glbStdout)

            if glbExit != 0 || parsedSummary?.ok == false {
                let effectiveExit = glbExit != 0 ? glbExit : 1
                let detail = formatEvalSummary(
                    parsedSummary,
                    exitCode: effectiveExit,
                    fallbackOutput: combinedOutput(stdout: glbStdout, stderr: glbStderr),
                    glbPath: nil,
                    objPath: nil,
                    quadPath: nil,
                    isoPath: nil
                )
                return (detail, true)
            }

            // 2. Export .obj (with matching --scene & unit)
            var objArgs = ["eval", "--scene", "--unit", unit, strict ? "--strict" : "--no-strict", "--out", outOBJURL.path]
            if !skipRenders {
                objArgs += ["--render", isoPNGURL.path, "--view", "iso", "--size", String(size)]
            }
            objArgs.append(scriptURL.path)
            let (objExit, objStdout, objStderr) = await runSculta(
                nodeURL: nodeURL,
                scultaURL: scultaURL,
                arguments: objArgs,
                workingDirectory: workspaceURL,
                timeoutSeconds: 90
            )

            var output = formatEvalSummary(
                parsedSummary,
                exitCode: glbExit,
                fallbackOutput: combinedOutput(stdout: glbStdout, stderr: glbStderr),
                glbPath: outGLBRel,
                objPath: objExit == 0 ? outOBJRel : nil,
                quadPath: skipRenders ? nil : quadPNGRel,
                isoPath: (!skipRenders && objExit == 0) ? isoPNGRel : nil
            )
            if objExit != 0 {
                output += "\nWARNING: OBJ/iso export exited \(objExit): \(combinedOutput(stdout: objStdout, stderr: objStderr))"
            }
            return (output, false)

        default:
            return ("Unknown sculta_3d action '\(action)'. Supported actions: spec, eval, lint, render.", true)
        }
    }

    /// Parses the JSON emitted by `sculta eval --scene --strict --critique --json`.
    public static func parseEvalJSON(_ stdout: String) -> ScultaEvalSummary? {
        guard let jsonData = extractFirstJSONObject(from: stdout),
              let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            return nil
        }

        let ok = (root["ok"] as? Bool) ?? false
        let elapsedMs = (root["elapsed_ms"] as? Double) ?? 0
        let rawText = (root["text"] as? String) ?? ""
        let errorMessage = extractErrorMessage(from: root)

        var parts: [ScultaPartStats] = []
        var totalVerts = 0
        var totalFaces = 0
        var totalTris = 0
        var allWatertight = true
        var totalNonManifold = 0
        var globalMin: [Double]?
        var globalMax: [Double]?

        if let partsDict = root["parts"] as? [String: [String: Any]] {
            for name in partsDict.keys.sorted() {
                guard let p = partsDict[name] else { continue }
                let verts = (p["verts"] as? Int) ?? 0
                let faces = (p["faces"] as? Int) ?? 0
                let tris = (p["tris"] as? Int) ?? (faces * 2)
                let wt = (p["watertight"] as? Bool) ?? false
                let nmE = (p["non_manifold_edges"] as? Int) ?? 0
                let nmV = (p["non_manifold_verts"] as? Int) ?? 0
                let bEdges = (p["boundary_edges"] as? Int) ?? 0
                let degen = (p["degenerate_faces"] as? Int) ?? 0
                let bMin = (p["bbox_min"] as? [Double]) ?? []
                let bMax = (p["bbox_max"] as? [Double]) ?? []
                let sz = (p["size"] as? [Double]) ?? []

                parts.append(ScultaPartStats(
                    name: name,
                    verts: verts,
                    faces: faces,
                    tris: tris,
                    watertight: wt,
                    nonManifoldEdges: nmE,
                    nonManifoldVerts: nmV,
                    boundaryEdges: bEdges,
                    degenerateFaces: degen,
                    bboxMin: bMin,
                    bboxMax: bMax,
                    size: sz
                ))

                totalVerts += verts
                totalFaces += faces
                totalTris += tris
                if !wt { allWatertight = false }
                totalNonManifold += (nmE + nmV)

                if bMin.count == 3, bMax.count == 3 {
                    if var curMin = globalMin, var curMax = globalMax {
                        for i in 0..<3 {
                            curMin[i] = min(curMin[i], bMin[i])
                            curMax[i] = max(curMax[i], bMax[i])
                        }
                        globalMin = curMin
                        globalMax = curMax
                    } else {
                        globalMin = bMin
                        globalMax = bMax
                    }
                }
            }
        }

        var lintClean = true
        var lintFindings: [String] = []
        var lintContactsText = ""
        if let lint = root["lint"] as? [String: Any] {
            lintClean = (lint["clean"] as? Bool) ?? true
            lintContactsText = (lint["text"] as? String) ?? ""
            if let findings = lint["findings"] as? [Any] {
                for item in findings {
                    if let str = item as? String {
                        lintFindings.append(str)
                    } else if let dict = item as? [String: Any] {
                        let msg = (dict["message"] as? String)
                            ?? (dict["summary"] as? String)
                            ?? (dict["kind"] as? String)
                            ?? String(describing: dict)
                        lintFindings.append(msg)
                    }
                }
            }
        }

        return ScultaEvalSummary(
            ok: ok,
            elapsedMs: elapsedMs,
            parts: parts,
            totalVerts: totalVerts,
            totalFaces: totalFaces,
            totalTris: totalTris,
            allWatertight: allWatertight,
            totalNonManifold: totalNonManifold,
            bboxMin: globalMin,
            bboxMax: globalMax,
            lintClean: lintClean,
            lintFindings: lintFindings,
            lintContactsText: lintContactsText,
            rawText: rawText,
            errorMessage: errorMessage
        )
    }

    /// Extracts an actionable error string from Sculta JSON payloads (`error`, `message`, or `errors` array).
    private static func extractErrorMessage(from root: [String: Any]) -> String? {
        if let errStr = root["error"] as? String {
            let trimmed = errStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let errDict = root["error"] as? [String: Any] {
            if let msg = (errDict["message"] as? String) ?? (errDict["detail"] as? String) {
                let trimmed = msg.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        if let msgStr = root["message"] as? String {
            let trimmed = msgStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let errArr = root["errors"] as? [Any], !errArr.isEmpty {
            let parts = errArr.compactMap { item -> String? in
                if let s = item as? String { return s }
                if let d = item as? [String: Any] { return (d["message"] as? String) ?? String(describing: d) }
                return nil
            }
            let joined = parts.joined(separator: "; ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { return joined }
        }
        return nil
    }

    // MARK: - Subprocess Runner

    private static func runSculta(
        nodeURL: URL,
        scultaURL: URL,
        arguments: [String],
        workingDirectory: URL,
        timeoutSeconds: TimeInterval
    ) async -> (exitCode: Int32, stdout: String, stderr: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = nodeURL
                process.arguments = [scultaURL.path] + arguments
                process.currentDirectoryURL = workingDirectory

                var env = ProcessInfo.processInfo.environment
                let nodeDir = nodeURL.deletingLastPathComponent().path
                let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
                if !existingPath.split(separator: ":").contains(Substring(nodeDir)) {
                    env["PATH"] = "\(nodeDir):/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
                }
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice

                let stdoutBox = OSAllocatedUnfairLock<Data>(initialState: Data())
                let stderrBox = OSAllocatedUnfairLock<Data>(initialState: Data())
                let maxBytes = 512 * 1024

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    stdoutBox.withLock { data in
                        if data.count < maxBytes {
                            data.append(chunk.prefix(maxBytes - data.count))
                        }
                    }
                }
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    stderrBox.withLock { data in
                        if data.count < maxBytes {
                            data.append(chunk.prefix(maxBytes - data.count))
                        }
                    }
                }

                let sem = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in sem.signal() }

                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(returning: (-1, "", error.localizedDescription))
                    return
                }

                try? stdoutPipe.fileHandleForWriting.close()
                try? stderrPipe.fileHandleForWriting.close()

                var timedOut = false
                if sem.wait(timeout: .now() + max(1.0, timeoutSeconds)) == .timedOut {
                    timedOut = true
                    process.terminate()
                    if sem.wait(timeout: .now() + 2.0) == .timedOut {
                        kill(process.processIdentifier, SIGKILL)
                        _ = sem.wait(timeout: .now() + 1.0)
                    }
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                if !timedOut {
                    let tailOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let tailErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    if !tailOut.isEmpty { stdoutBox.withLock { $0.append(tailOut.prefix(max(0, maxBytes - $0.count))) } }
                    if !tailErr.isEmpty { stderrBox.withLock { $0.append(tailErr.prefix(max(0, maxBytes - $0.count))) } }
                }
                try? stdoutPipe.fileHandleForReading.close()
                try? stderrPipe.fileHandleForReading.close()

                let outText = stdoutBox.withLock { String(decoding: $0, as: UTF8.self) }
                let errText = stderrBox.withLock { String(decoding: $0, as: UTF8.self) }
                if timedOut {
                    continuation.resume(returning: (124, outText, errText + "\nSculta timed out after \(Int(timeoutSeconds))s."))
                } else {
                    continuation.resume(returning: (process.terminationStatus, outText, errText))
                }
            }
        }
    }

    // MARK: - Formatting & Path Helpers

    private struct ResolvedScript {
        let url: URL?
        let relativePath: String
        let error: String?
    }

    private static func resolveScriptInput(
        args: [String: Any],
        workspaceURL: URL,
        allowedWritePaths: Set<String>?
    ) -> ResolvedScript? {
        let rawPath = nonEmpty(args["path"] as? String) ?? "scene.sculta"
        guard let target = LocalAgentLoopRunner.resolveSafePath(rawPath, within: workspaceURL) else {
            return ResolvedScript(url: nil, relativePath: rawPath, error: "Refused path outside workspace: \(rawPath)")
        }
        if let inlineScript = args["script"] as? String, !inlineScript.isEmpty {
            if let allowedWritePaths, !LocalAgentLoopRunner.isWritePathAllowed(target, within: workspaceURL, allowedWritePaths: allowedWritePaths) {
                return ResolvedScript(url: nil, relativePath: rawPath, error: "Write refused outside allowed paths: \(rawPath)")
            }
            do {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try inlineScript.write(to: target, atomically: true, encoding: .utf8)
            } catch {
                return ResolvedScript(url: nil, relativePath: rawPath, error: "Failed to write \(rawPath): \(error.localizedDescription)")
            }
        } else if !FileManager.default.fileExists(atPath: target.path) {
            return ResolvedScript(url: nil, relativePath: rawPath, error: "Sculta script not found: \(rawPath)")
        }
        return ResolvedScript(url: target, relativePath: rawPath, error: nil)
    }

    private static func resolveWritablePath(
        _ rawPath: String,
        workspaceURL: URL,
        allowedWritePaths: Set<String>?
    ) -> URL? {
        guard let target = LocalAgentLoopRunner.resolveSafePath(rawPath, within: workspaceURL) else {
            return nil
        }
        if let allowedWritePaths, !LocalAgentLoopRunner.isWritePathAllowed(target, within: workspaceURL, allowedWritePaths: allowedWritePaths) {
            return nil
        }
        return target
    }

    private static func stemPath(for relativePath: String) -> String {
        if relativePath.lowercased().hasSuffix(".sculta") {
            return String(relativePath.dropLast(".sculta".count))
        }
        return (relativePath as NSString).deletingPathExtension
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func sanitizedUnit(_ raw: String?) -> String {
        let allowed: Set<String> = ["m", "cm", "mm", "um", "in", "ft"]
        let lower = (raw ?? "m").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allowed.contains(lower) ? lower : "m"
    }

    private static func sanitizedView(_ raw: String?) -> String {
        let allowed: Set<String> = ["quad", "iso", "front", "right", "back", "left", "top"]
        let lower = (raw ?? "quad").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allowed.contains(lower) ? lower : "quad"
    }

    private static func combinedOutput(stdout: String, stderr: String) -> String {
        let sOut = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let sErr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if sOut.isEmpty { return sErr }
        if sErr.isEmpty { return sOut }
        return "\(sOut)\n\(sErr)"
    }

    private static func extractFirstJSONObject(from text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) {
            return data
        }
        guard let start = trimmed.firstIndex(of: "{"),
              let end = trimmed.lastIndex(of: "}"),
              start < end else {
            return nil
        }
        return String(trimmed[start...end]).data(using: .utf8)
    }

    private static func formatLintResponse(stdout: String, stderr: String, exitCode: Int32, scriptRelativePath: String) -> String {
        if let data = extractFirstJSONObject(from: stdout),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let clean = (root["clean"] as? Bool) ?? (exitCode == 0)
            let text = (root["text"] as? String) ?? ""
            let errMsg = extractErrorMessage(from: root)
            let findingsCount = (root["findings"] as? [Any])?.count ?? 0
            let contactsCount = (root["contacts"] as? [Any])?.count ?? 0
            var lines = [
                "SCULTA LINT [\(scriptRelativePath)] clean=\(clean) findings=\(findingsCount) contacts=\(contactsCount) exit=\(exitCode)",
            ]
            if let errMsg, !errMsg.isEmpty {
                lines.append("ERROR: \(errMsg)")
            }
            if !text.isEmpty {
                lines.append(text)
            }
            if !stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append(stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return String(lines.joined(separator: "\n").prefix(16_000))
        }
        return String("SCULTA LINT exit=\(exitCode)\n\(combinedOutput(stdout: stdout, stderr: stderr))".prefix(16_000))
    }

    private static func formatEvalSummary(
        _ summary: ScultaEvalSummary?,
        exitCode: Int32,
        fallbackOutput: String,
        glbPath: String?,
        objPath: String?,
        quadPath: String?,
        isoPath: String?
    ) -> String {
        guard let s = summary else {
            return String("SCULTA EVAL FAIL(exit=\(exitCode))\n\(fallbackOutput)".prefix(18_000))
        }

        let evalFailed = exitCode != 0 || !s.ok
        var lines: [String] = []
        let wtStatus = s.parts.isEmpty && evalFailed ? "n/a" : (s.allWatertight ? "ok" : "FAIL")
        let bboxStr: String
        if let bMin = s.bboxMin, let bMax = s.bboxMax, bMin.count == 3, bMax.count == 3 {
            bboxStr = String(
                format: "[%.2f,%.2f,%.2f]..[%.2f,%.2f,%.2f]",
                bMin[0], bMin[1], bMin[2], bMax[0], bMax[1], bMax[2]
            )
        } else {
            bboxStr = "n/a"
        }

        lines.append(
            String(
                format: "SCULTA EVAL %@ [%.2fms] parts=%d V=%d F=%d tris=%d WT=%@ NM=%d bbox=%@",
                evalFailed ? "FAIL(exit=\(exitCode))" : "OK",
                s.elapsedMs,
                s.parts.count,
                s.totalVerts,
                s.totalFaces,
                s.totalTris,
                wtStatus,
                s.totalNonManifold,
                bboxStr
            )
        )

        if evalFailed {
            let trimmedError = s.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let trimmedRawText = s.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedFallback = fallbackOutput.trimmingCharacters(in: .whitespacesAndNewlines)

            if !trimmedError.isEmpty {
                lines.append("ERROR: \(trimmedError)")
            } else if !trimmedRawText.isEmpty {
                lines.append("ERROR: \(trimmedRawText)")
            } else if !trimmedFallback.isEmpty {
                lines.append("ERROR: \(String(trimmedFallback.prefix(2_000)))")
            } else {
                lines.append("ERROR: Sculta exited with code \(exitCode) without diagnostic details.")
            }

            if !trimmedRawText.isEmpty && trimmedRawText != trimmedError {
                lines.append(String(trimmedRawText.prefix(2_000)))
            }

            lines.append("HINT: Fix the reported line/expression in the .sculta script before retrying (Sculta-Pipe is a DSL, not full Python — e.g. list multiplication like [x]*N is unsupported; use explicit lists or loops). Call sculta_3d(action: \"spec\") if unsure about syntax.")
        }

        if let glbPath { lines.append("EXPORTED_GLB: \(glbPath)") }
        if let objPath { lines.append("EXPORTED_OBJ: \(objPath)") }
        if let quadPath { lines.append("RENDERED_QUAD: \(quadPath)") }
        if let isoPath { lines.append("RENDERED_ISO: \(isoPath)") }

        if !evalFailed || !s.lintFindings.isEmpty || !s.lintContactsText.isEmpty {
            lines.append("LINT: clean=\(s.lintClean) findings=\(s.lintFindings.count)")
        }
        if !s.lintContactsText.isEmpty {
            lines.append(s.lintContactsText)
        }
        if !s.lintFindings.isEmpty {
            lines.append("FINDINGS:")
            for f in s.lintFindings.prefix(20) {
                lines.append("  - \(f)")
            }
        }

        // Include compact per-part breakdown (up to 40 parts)
        if !s.parts.isEmpty {
            lines.append("PARTS (\(s.parts.count)):")
            for p in s.parts.prefix(40) {
                let pwt = p.watertight ? "ok" : "OPEN(B=\(p.boundaryEdges))"
                lines.append("  - \(p.name): V=\(p.verts) F=\(p.faces) tris=\(p.tris) WT=\(pwt) NM=\(p.nonManifoldTotal)")
            }
            if s.parts.count > 40 {
                lines.append("  … (\(s.parts.count - 40) more parts)")
            }
        }

        return String(lines.joined(separator: "\n").prefix(18_000))
    }
}
