import Foundation
import Testing
@testable import MaiaCore

struct HuggingFaceCatalogTests {
    @Test func shouldBuildCatalogURLParseModelsAndTargetUnifiedAIModelsStorage() {
        let mlxURL = HuggingFaceCatalog.buildCatalogURL(
            format: .mlx,
            sort: .trending,
            query: "qwen4",
            limit: 20
        )
        let components = URLComponents(url: mlxURL, resolvingAgainstBaseURL: false)
        let queryItems = Dictionary(uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(mlxURL.host() == "huggingface.co")
        #expect(mlxURL.path() == "/api/models")
        #expect(queryItems["filter"] == "mlx")
        #expect(queryItems["sort"] == "trendingScore")
        #expect(queryItems["direction"] == "-1")
        #expect(queryItems["limit"] == "20")
        #expect(queryItems["search"] == "qwen4")

        let newestGGUF = HuggingFaceCatalog.buildCatalogURL(format: .gguf, sort: .newest, limit: 10)
        #expect(newestGGUF.absoluteString.contains("filter=gguf"))
        #expect(newestGGUF.absoluteString.contains("sort=createdAt"))

        let json = Data("""
        [
          {
            "id": "mlx-community/Qwen4-35B-A3B-4bit",
            "author": "mlx-community",
            "downloads": 12450,
            "likes": 320,
            "trendingScore": 88.5,
            "createdAt": "2026-12-08T10:00:00.000Z",
            "tags": ["mlx", "text-generation"],
            "pipeline_tag": "text-generation"
          },
          {
            "modelId": "bartowski/Inkling-2-Mini-GGUF",
            "downloads": 4200,
            "likes": 95,
            "tags": ["gguf"]
          }
        ]
        """.utf8)
        let models = HuggingFaceCatalog.parseModelsJSON(json, fallbackFormat: .mlx)
        #expect(models.count == 2)
        #expect(models[0].id == "mlx-community/Qwen4-35B-A3B-4bit")
        #expect(models[0].format == .mlx)
        #expect(models[0].shortName == "Qwen4-35B-A3B-4bit")
        #expect(models[0].trendingScore == 88.5)
        #expect(models[1].id == "bartowski/Inkling-2-Mini-GGUF")
        #expect(models[1].format == .gguf)
        #expect(models[1].author == "bartowski")

        // Download plans strictly target ~/AI-Models/mlx/<name> or ~/AI-Models/gguf/<name> with HF_HOME=~/AI-Models/hf-cache
        let fakeHome = URL(fileURLWithPath: "/Users/testuser", isDirectory: true)
        let mlxPlan = HuggingFaceCatalog.buildDownloadPlan(
            repoID: "mlx-community/Qwen4-35B-A3B-4bit",
            format: .mlx,
            homeDirectory: fakeHome,
            preferredCLI: "/opt/homebrew/bin/hf"
        )
        #expect(mlxPlan.destinationDirectory.path == "/Users/testuser/AI-Models/mlx/Qwen4-35B-A3B-4bit")
        #expect(mlxPlan.hfHomeDirectory.path == "/Users/testuser/AI-Models/hf-cache")
        #expect(mlxPlan.environment["HF_HOME"] == "/Users/testuser/AI-Models/hf-cache")
        #expect(mlxPlan.environment["AI_MODELS_DIR"] == "/Users/testuser/AI-Models")
        #expect(mlxPlan.shellCommand.contains("HF_HOME=/Users/testuser/AI-Models/hf-cache"))
        #expect(mlxPlan.shellCommand.contains("--local-dir /Users/testuser/AI-Models/mlx/Qwen4-35B-A3B-4bit"))

        let ggufPlan = HuggingFaceCatalog.buildDownloadPlan(
            repoID: "bartowski/Inkling-2-Mini-GGUF",
            format: .gguf,
            homeDirectory: fakeHome,
            preferredCLI: "huggingface-cli"
        )
        #expect(ggufPlan.destinationDirectory.path == "/Users/testuser/AI-Models/gguf/Inkling-2-Mini-GGUF")
        #expect(ggufPlan.shellCommand.contains("huggingface-cli download bartowski/Inkling-2-Mini-GGUF --local-dir /Users/testuser/AI-Models/gguf/Inkling-2-Mini-GGUF"))

        // Malicious repo IDs cannot escape ~/AI-Models/
        let sanitizedTarget = HuggingFaceCatalog.targetDirectory(
            for: "evil/../../etc",
            format: .mlx,
            homeDirectory: fakeHome
        )
        #expect(sanitizedTarget.path.hasPrefix("/Users/testuser/AI-Models/mlx/"))
    }
}
