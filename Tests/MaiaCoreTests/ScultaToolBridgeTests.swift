import Foundation
import Testing
@testable import MaiaCore

struct ScultaToolBridgeTests {
    @Test func parsesEvalJSONSummary() {
        let sampleJSON = """
        {
          "ok": true,
          "elapsed_ms": 12.4,
          "parts": {
            "base": {
              "verts": 8, "edges": 12, "faces": 6, "tris": 12,
              "watertight": true, "non_manifold_edges": 0, "non_manifold_verts": 0,
              "boundary_edges": 0, "degenerate_faces": 0,
              "bbox_min": [-2.0, -2.0, 0.0], "bbox_max": [2.0, 2.0, 0.2], "size": [4.0, 4.0, 0.2]
            },
            "roof_main": {
              "verts": 12, "edges": 18, "faces": 8, "tris": 16,
              "watertight": true, "non_manifold_edges": 0, "non_manifold_verts": 0,
              "boundary_edges": 0, "degenerate_faces": 0,
              "bbox_min": [-1.5, -1.5, 2.0], "bbox_max": [1.5, 1.5, 3.4], "size": [3.0, 3.0, 1.4]
            }
          },
          "lint": {
            "clean": true,
            "findings": [],
            "text": "OK lint: 0 findings\\ncontacts: base<->roof_main=CONTACT"
          },
          "text": "OK"
        }
        """

        let summary = ScultaToolBridge.parseEvalJSON(sampleJSON)
        #expect(summary != nil)
        #expect(summary?.ok == true)
        #expect(summary?.parts.count == 2)
        #expect(summary?.totalVerts == 20)
        #expect(summary?.totalFaces == 14)
        #expect(summary?.totalTris == 28)
        #expect(summary?.allWatertight == true)
        #expect(summary?.totalNonManifold == 0)
        #expect(summary?.lintClean == true)
        #expect(summary?.bboxMin == [-2.0, -2.0, 0.0])
        #expect(summary?.bboxMax == [2.0, 2.0, 3.4])
    }

    @Test func detectsSculta3DPromptTriggers() {
        #expect(LocalAgentLoopRunner.shouldInjectSculta3DProtocol(for: "Build a Japanese house 3D diorama in Sculta and export .glb"))
        #expect(LocalAgentLoopRunner.shouldInjectSculta3DProtocol(for: "Export an .obj mesh of a lantern"))
        #expect(!LocalAgentLoopRunner.shouldInjectSculta3DProtocol(for: "Fix the SwiftUI sidebar spacing bug"))
    }

    @Test func autoApprovesScultaUnderAutoWorkspacePolicy() {
        let call = LocalToolCall(id: "c1", name: "sculta_3d", argumentsJSON: #"{"action":"eval","path":"house.sculta"}"#)
        #expect(LocalAgentLoopRunner.isMutatingTool("sculta_3d"))
        #expect(!LocalAgentLoopRunner.requiresApproval(for: call, policy: .autoWorkspace))
        #expect(LocalAgentLoopRunner.requiresApproval(for: call, policy: .askEveryTime))
    }

    @Test func endToEndScultaSpecAndEvalInTempWorkspace() async throws {
        // Runs when isolated runtime is installed at ~/.maiachat/tools/sculta
        guard ScultaToolBridge.detectNodeExecutable() != nil,
              ScultaToolBridge.detectScultaExecutable() != nil else {
            return
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appending(path: "maia-sculta-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let (specOut, specErr) = await ScultaToolBridge.execute(
            arguments: ["action": "spec"],
            workspaceURL: tmpDir
        )
        #expect(!specErr)
        #expect(specOut.contains("Sculta-Pipe"))

        let script = """
        base = box(2, 2, 0.2) | align_z0(0) | mat("stone", color=(0.7, 0.7, 0.68), roughness=0.8) | group("ground")
        body = box(1.2, 1.2, 1.0) | align_z0(0.2) | mat("wall", color=(0.9, 0.88, 0.82), roughness=0.6) | group("walls")
        roof_cap = box(1.4, 1.4, 0.2) | align_z0(1.2) | mat("tile", color=(0.2, 0.28, 0.38), roughness=0.5) | group("roof")
        """

        let (evalOut, evalErr) = await ScultaToolBridge.execute(
            arguments: [
                "action": "eval",
                "path": "mini.sculta",
                "script": script,
                "size": 256,
            ],
            workspaceURL: tmpDir
        )
        #expect(!evalErr)
        #expect(evalOut.contains("WT=ok"))
        #expect(evalOut.contains("NM=0"))
        #expect(evalOut.contains("EXPORTED_GLB: mini.glb"))
        #expect(evalOut.contains("EXPORTED_OBJ: mini.obj"))
        #expect(FileManager.default.fileExists(atPath: tmpDir.appending(path: "mini.glb").path))
        #expect(FileManager.default.fileExists(atPath: tmpDir.appending(path: "mini.obj").path))
        #expect(FileManager.default.fileExists(atPath: tmpDir.appending(path: "mini_quad.png").path))
        #expect(FileManager.default.fileExists(atPath: tmpDir.appending(path: "mini_iso.png").path))
    }

    @Test func surfacesActionableErrorMessageOnScultaEvalSyntaxFailure() async throws {
        let errorJSON = #"{"ok":false,"error":"line 3: arithmetic: expected number"}"#
        let parsed = ScultaToolBridge.parseEvalJSON(errorJSON)
        #expect(parsed != nil)
        #expect(parsed?.ok == false)
        #expect(parsed?.errorMessage == "line 3: arithmetic: expected number")

        guard ScultaToolBridge.detectNodeExecutable() != nil,
              ScultaToolBridge.detectScultaExecutable() != nil else {
            return
        }

        let tmpDir = FileManager.default.temporaryDirectory
            .appending(path: "maia-sculta-err-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Exact broken script from the nobita-3d runaway (`[(0,0,90)]*11` triggers line 3 arithmetic error)
        let brokenScript = """
        units("m")
        wall_block = box(0.9,0.18,1.1)
        inst(wall_block, at=[(-6.9,-4.9+i*0.98,0.55) for i in range(11)], rot=[(0,0,90)]*11, group="wall/left", name="wall_block")
        """

        let (output, isError) = await ScultaToolBridge.execute(
            arguments: [
                "action": "eval",
                "path": "broken.sculta",
                "script": brokenScript,
                "skip_renders": true,
            ],
            workspaceURL: tmpDir
        )
        #expect(isError)
        #expect(output.contains("SCULTA EVAL FAIL"))
        #expect(output.contains("ERROR: line 3: arithmetic: expected number"))
        #expect(output.contains("HINT:"))
        #expect(!output.contains("WT=ok"))
    }
}
