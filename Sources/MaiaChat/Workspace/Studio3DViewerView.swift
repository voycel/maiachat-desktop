import AppKit
import MaiaCore
import Observation
import SwiftUI
import WebKit

/// Builds the 100% offline self-contained HTML document for the MaiaChat Architectural 3D Diorama Viewer.
/// Uses the MIT-licensed bundled `viewer_bundle.js` (Three.js + OrbitControls + GLTFLoader + OBJLoader + RoomEnvironment).
enum Studio3DViewerHTMLBuilder {
    static func loadBundledThreeJS() -> String? {
        let candidates: [URL?] = [
            Bundle.module.url(forResource: "viewer_bundle", withExtension: "js", subdirectory: "Studio3DViewer"),
            Bundle.module.url(forResource: "viewer_bundle", withExtension: "js"),
            Bundle.main.resourceURL?.appending(path: "MaiaChat_MaiaChat.bundle/Studio3DViewer/viewer_bundle.js"),
            Bundle.main.resourceURL?.appending(path: "Studio3DViewer/viewer_bundle.js"),
            FileManager.default.homeDirectoryForCurrentUser.appending(path: ".maiachat/tools/sculta/viewer_bundle.js"),
        ]
        for case let url? in candidates {
            if let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                return text
            }
        }
        return nil
    }

    static func buildHTML(viewerBundleJS: String, initialModelName: String? = nil) -> String {
        let escapedTitle = (initialModelName ?? "3D Studio Viewer")
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")

        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width,initial-scale=1" />
        <title>\(escapedTitle)</title>
        <style>
          :root {
            --bg-hud: rgba(18, 19, 22, 0.84);
            --bg-control: rgba(255, 255, 255, 0.05);
            --bg-control-hover: rgba(255, 255, 255, 0.11);
            --bg-control-active: rgba(217, 155, 67, 0.18);
            --hairline: rgba(255, 255, 255, 0.10);
            --hairline-strong: rgba(255, 255, 255, 0.18);
            --text-primary: #F2F2F0;
            --text-secondary: #B6B7B3;
            --text-muted: #7E807B;
            --accent: #D99B43;
            --accent-border: rgba(217, 155, 67, 0.55);
            --radius-panel: 12px;
            --radius-control: 8px;
          }
          * { box-sizing: border-box; user-select: none; -webkit-user-select: none; }
          html, body {
            margin: 0;
            padding: 0;
            width: 100%;
            height: 100%;
            overflow: hidden;
            background: #141518;
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
            color: var(--text-primary);
            -webkit-font-smoothing: antialiased;
          }
          #viewport {
            position: fixed;
            inset: 0;
            width: 100%;
            height: 100%;
          }
          #viewport canvas {
            display: block;
            width: 100%;
            height: 100%;
            outline: none;
          }
          .hud-panel {
            position: fixed;
            background: var(--bg-hud);
            backdrop-filter: blur(14px);
            -webkit-backdrop-filter: blur(14px);
            border: 1px solid var(--hairline);
            border-radius: var(--radius-panel);
            box-shadow: 0 8px 28px rgba(0, 0, 0, 0.24);
          }
          /* Top-Left Architectural Telemetry Card */
          #hud-info {
            top: 12px;
            left: 12px;
            padding: 12px 14px;
            min-width: 224px;
            max-width: 300px;
          }
          .info-header {
            display: flex;
            align-items: center;
            gap: 8px;
            margin-bottom: 8px;
          }
          .status-dot {
            width: 7px;
            height: 7px;
            border-radius: 50%;
            background: var(--accent);
            flex-shrink: 0;
          }
          #model-title {
            font-size: 13px;
            font-weight: 500;
            color: var(--text-primary);
            white-space: nowrap;
            overflow: hidden;
            text-overflow: ellipsis;
          }
          .stats-grid {
            display: grid;
            grid-template-columns: repeat(2, minmax(0, 1fr));
            gap: 6px 12px;
            padding-top: 8px;
            border-top: 1px solid var(--hairline);
          }
          .stat-cell {
            display: flex;
            flex-direction: column;
            gap: 2px;
          }
          .stat-label {
            font-size: 10.5px;
            color: var(--text-muted);
          }
          .stat-value {
            font-family: ui-monospace, "SF Mono", Menlo, monospace;
            font-size: 12px;
            font-weight: 500;
            font-variant-numeric: tabular-nums;
            color: var(--text-primary);
          }
          /* Top-Right Compact Tools */
          #hud-tools {
            top: 12px;
            right: 12px;
            padding: 4px;
            display: flex;
            align-items: center;
            gap: 4px;
          }
          /* Bottom Control Dock */
          #hud-dock {
            left: 12px;
            right: 12px;
            bottom: 12px;
            padding: 10px 12px;
            display: flex;
            flex-direction: column;
            gap: 8px;
          }
          .dock-row {
            display: flex;
            align-items: center;
            justify-content: space-between;
            flex-wrap: wrap;
            gap: 8px;
          }
          .btn-group {
            display: flex;
            align-items: center;
            gap: 4px;
            flex-wrap: wrap;
          }
          .group-label {
            font-size: 11px;
            font-weight: 500;
            color: var(--text-muted);
            margin-right: 4px;
          }
          .hud-btn {
            appearance: none;
            border: 1px solid transparent;
            background: var(--bg-control);
            color: var(--text-secondary);
            font-family: inherit;
            font-size: 11.5px;
            font-weight: 500;
            height: 28px;
            padding: 0 10px;
            border-radius: var(--radius-control);
            cursor: pointer;
            display: inline-flex;
            align-items: center;
            gap: 6px;
            transition: background-color 140ms ease, color 140ms ease, border-color 140ms ease;
          }
          .hud-btn:hover {
            background: var(--bg-control-hover);
            color: var(--text-primary);
          }
          .hud-btn.active {
            background: var(--bg-control-active);
            border-color: var(--accent-border);
            color: var(--text-primary);
          }
          .hud-btn svg {
            width: 14px;
            height: 14px;
            stroke: currentColor;
            stroke-width: 1.5;
            fill: none;
            flex-shrink: 0;
          }
          /* Roof Lift Cutaway Slider */
          .slider-wrap {
            display: flex;
            align-items: center;
            gap: 10px;
            flex: 1;
            min-width: 196px;
            max-width: 340px;
            padding: 0 10px;
            height: 28px;
            border-radius: var(--radius-control);
            background: var(--bg-control);
            border: 1px solid var(--hairline);
          }
          .slider-label {
            font-size: 11.5px;
            font-weight: 500;
            color: var(--text-secondary);
            white-space: nowrap;
          }
          #roof-slider {
            -webkit-appearance: none;
            appearance: none;
            flex: 1;
            height: 3px;
            border-radius: 2px;
            background: rgba(255, 255, 255, 0.18);
            outline: none;
            cursor: pointer;
          }
          #roof-slider::-webkit-slider-thumb {
            -webkit-appearance: none;
            appearance: none;
            width: 13px;
            height: 13px;
            border-radius: 50%;
            background: var(--accent);
            border: 2px solid #16171B;
            cursor: pointer;
          }
          #roof-pct {
            font-family: ui-monospace, "SF Mono", Menlo, monospace;
            font-size: 11.5px;
            font-variant-numeric: tabular-nums;
            color: var(--text-primary);
            min-width: 34px;
            text-align: right;
          }
          #empty-banner {
            position: fixed;
            inset: 0;
            display: flex;
            flex-direction: column;
            align-items: center;
            justify-content: center;
            gap: 6px;
            pointer-events: none;
            color: var(--text-secondary);
            font-size: 12.5px;
          }
          #empty-banner.hidden { display: none; }
          #error-toast {
            position: fixed;
            top: 52px;
            right: 12px;
            max-width: 320px;
            padding: 8px 12px;
            border-radius: var(--radius-control);
            background: rgba(160, 42, 42, 0.92);
            border: 1px solid rgba(255, 160, 160, 0.25);
            color: #FFF4F4;
            font-size: 11.5px;
            display: none;
          }
        </style>
        </head>
        <body>
        <div id="viewport"></div>

        <div id="hud-info" class="hud-panel">
          <div class="info-header">
            <span class="status-dot"></span>
            <span id="model-title">Loading scene…</span>
          </div>
          <div class="stats-grid">
            <div class="stat-cell">
              <span class="stat-label">Triangles</span>
              <span class="stat-value" id="stat-tris">—</span>
            </div>
            <div class="stat-cell">
              <span class="stat-label">Parts</span>
              <span class="stat-value" id="stat-parts">—</span>
            </div>
            <div class="stat-cell">
              <span class="stat-label">Materials</span>
              <span class="stat-value" id="stat-mats">—</span>
            </div>
            <div class="stat-cell">
              <span class="stat-label">File size</span>
              <span class="stat-value" id="stat-size">—</span>
            </div>
          </div>
        </div>

        <div id="hud-tools" class="hud-panel">
          <button class="hud-btn" id="btn-wireframe" title="Toggle wireframe overlay">
            <svg viewBox="0 0 24 24"><path d="M12 3 3 8l9 5 9-5-9-5Z"/><path d="M3 16l9 5 9-5"/><path d="M3 12l9 5 9-5"/></svg>
            Wireframe
          </button>
          <button class="hud-btn active" id="btn-grid" title="Toggle architectural ground grid">
            <svg viewBox="0 0 24 24"><rect x="3" y="3" width="18" height="18" rx="1"/><path d="M3 9h18M3 15h18M9 3v18M15 3v18"/></svg>
            Grid
          </button>
          <button class="hud-btn" id="btn-reset" title="Reset camera framing">
            <svg viewBox="0 0 24 24"><path d="M3 12a9 9 0 1 0 3-6.7L3 8"/><path d="M3 3v5h5"/></svg>
            Reset
          </button>
        </div>

        <div id="hud-dock" class="hud-panel">
          <div class="dock-row">
            <div class="btn-group" id="camera-group">
              <span class="group-label">Camera</span>
              <button class="hud-btn active" data-cam="hero">Hero 3/4</button>
              <button class="hud-btn" data-cam="front">Front</button>
              <button class="hud-btn" data-cam="right">Right</button>
              <button class="hud-btn" data-cam="rear">Rear</button>
              <button class="hud-btn" data-cam="left">Left</button>
              <button class="hud-btn" data-cam="zenith">Zenith</button>
            </div>
            <div class="slider-wrap">
              <span class="slider-label">Roof lift</span>
              <input id="roof-slider" type="range" min="0" max="100" step="1" value="0" />
              <span id="roof-pct">0%</span>
            </div>
          </div>
          <div class="dock-row">
            <div class="btn-group" id="lighting-group">
              <span class="group-label">Lighting</span>
              <button class="hud-btn active" data-mode="sunny">Sunny day</button>
              <button class="hud-btn" data-mode="golden">Golden hour</button>
              <button class="hud-btn" data-mode="night">Neon night</button>
              <button class="hud-btn" data-mode="clay">Clay studio</button>
            </div>
          </div>
        </div>

        <div id="empty-banner">Select a .glb or .obj file to inspect in 3D Studio</div>
        <div id="error-toast"></div>

        <script>
        \(viewerBundleJS)
        </script>
        <script>
        (function() {
          const { THREE, OrbitControls, GLTFLoader, OBJLoader, RoomEnvironment } = window.MaiaThree;
          const container = document.getElementById('viewport');
          const emptyBanner = document.getElementById('empty-banner');
          const errorToast = document.getElementById('error-toast');

          // Renderer
          const renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: 'high-performance', preserveDrawingBuffer: true });
          renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
          renderer.setSize(window.innerWidth, window.innerHeight);
          renderer.shadowMap.enabled = true;
          renderer.shadowMap.type = THREE.PCFSoftShadowMap;
          renderer.toneMapping = THREE.ACESFilmicToneMapping;
          renderer.toneMappingExposure = 1.08;
          renderer.outputColorSpace = THREE.SRGBColorSpace;
          container.appendChild(renderer.domElement);

          // Scene & Camera
          const scene = new THREE.Scene();
          scene.background = new THREE.Color(0xDCE6F0);

          const camera = new THREE.PerspectiveCamera(38, window.innerWidth / window.innerHeight, 0.05, 500);
          camera.position.set(10, 7.5, 11);

          const controls = new OrbitControls(camera, renderer.domElement);
          controls.enableDamping = true;
          controls.dampingFactor = 0.075;
          controls.maxPolarAngle = Math.PI * 0.495;
          controls.minDistance = 0.5;
          controls.maxDistance = 120;

          // Subtle studio IBL environment
          const pmremGenerator = new THREE.PMREMGenerator(renderer);
          const studioEnvRT = pmremGenerator.fromScene(new RoomEnvironment(), 0.04);
          scene.environment = studioEnvRT.texture;
          scene.environmentIntensity = 0.42;

          // Sky backdrop sphere (smooth architectural gradient)
          const skyGeo = new THREE.SphereGeometry(220, 32, 20);
          const skyUniforms = {
            topColor: { value: new THREE.Color(0x8FB7DC) },
            bottomColor: { value: new THREE.Color(0xEEF3F8) },
            offset: { value: 18 },
            exponent: { value: 0.65 }
          };
          const skyMat = new THREE.ShaderMaterial({
            uniforms: skyUniforms,
            side: THREE.BackSide,
            depthWrite: false,
            vertexShader: `
              varying vec3 vWorldPos;
              void main() {
                vec4 wp = modelMatrix * vec4(position, 1.0);
                vWorldPos = wp.xyz;
                gl_Position = projectionMatrix * viewMatrix * wp;
              }
            `,
            fragmentShader: `
              uniform vec3 topColor;
              uniform vec3 bottomColor;
              uniform float offset;
              uniform float exponent;
              varying vec3 vWorldPos;
              void main() {
                float h = normalize(vWorldPos + vec3(0.0, offset, 0.0)).y;
                gl_FragColor = vec4(mix(bottomColor, topColor, max(pow(max(h, 0.0), exponent), 0.0)), 1.0);
              }
            `
          });
          const skyDome = new THREE.Mesh(skyGeo, skyMat);
          scene.add(skyDome);

          // Lights
          const hemiLight = new THREE.HemisphereLight(0xF5FAFF, 0x7A7368, 0.85);
          scene.add(hemiLight);

          const keyLight = new THREE.DirectionalLight(0xFFF6E8, 2.45);
          keyLight.position.set(14, 22, 12);
          keyLight.castShadow = true;
          keyLight.shadow.mapSize.set(2048, 2048);
          keyLight.shadow.bias = -0.0004;
          keyLight.shadow.normalBias = 0.02;
          scene.add(keyLight);

          const fillLight = new THREE.DirectionalLight(0xC9DCF4, 0.65);
          fillLight.position.set(-14, 10, -10);
          scene.add(fillLight);

          const nightAccentGroup = new THREE.Group();
          scene.add(nightAccentGroup);

          // Architectural Ground Receiver & Grid
          const groundMat = new THREE.ShadowMaterial({ opacity: 0.28 });
          const groundPlane = new THREE.Mesh(new THREE.PlaneGeometry(180, 180), groundMat);
          groundPlane.rotation.x = -Math.PI / 2;
          groundPlane.position.y = -0.002;
          groundPlane.receiveShadow = true;
          scene.add(groundPlane);

          let gridHelper = new THREE.GridHelper(32, 32, 0x8D959E, 0xC4CBD2);
          gridHelper.position.y = -0.001;
          gridHelper.material.transparent = true;
          gridHelper.material.opacity = 0.45;
          scene.add(gridHelper);

          // State
          let modelRoot = null;
          let modelCenter = new THREE.Vector3(0, 1.5, 0);
          let modelRadius = 6.0;
          let modelHeight = 4.0;
          let activeLighting = 'sunny';
          let wireframeOn = false;
          let gridOn = true;
          let roofLiftFactor = 0;

          const originalMaterials = new Map(); // mesh.uuid -> Material | Material[]
          const clayMaterial = new THREE.MeshStandardMaterial({
            color: 0xDBD6CB,
            roughness: 0.88,
            metalness: 0.02,
          });
          let roofTargets = []; // { obj, baseY }

          // Camera lerp animation state
          let camAnim = null;

          function showError(msg) {
            if (!msg) {
              errorToast.style.display = 'none';
              return;
            }
            errorToast.textContent = msg;
            errorToast.style.display = 'block';
          }

          function formatNumber(n) {
            return Number(n || 0).toLocaleString('en-US');
          }

          function formatBytes(bytes) {
            if (!bytes || bytes <= 0) return '—';
            if (bytes < 1024) return bytes + ' B';
            if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + ' KB';
            return (bytes / (1024 * 1024)).toFixed(2) + ' MB';
          }

          function setCameraPreset(preset, instant = false) {
            document.querySelectorAll('#camera-group .hud-btn').forEach(b => {
              b.classList.toggle('active', b.dataset.cam === preset);
            });
            const d = Math.max(2.0, modelRadius * 2.35);
            const c = modelCenter.clone();
            let offset;
            switch (preset) {
              case 'front':
                offset = new THREE.Vector3(0, d * 0.24, d);
                break;
              case 'right':
                offset = new THREE.Vector3(d, d * 0.24, 0);
                break;
              case 'rear':
                offset = new THREE.Vector3(0, d * 0.24, -d);
                break;
              case 'left':
                offset = new THREE.Vector3(-d, d * 0.24, 0);
                break;
              case 'zenith':
                offset = new THREE.Vector3(0.01, d * 1.38, d * 0.14);
                break;
              case 'hero':
              default:
                offset = new THREE.Vector3(d * 0.72, d * 0.50, d * 0.78);
                break;
            }
            const targetPos = c.clone().add(offset);
            if (instant) {
              camera.position.copy(targetPos);
              controls.target.copy(c);
              controls.update();
              camAnim = null;
            } else {
              camAnim = {
                startPos: camera.position.clone(),
                endPos: targetPos,
                startTarget: controls.target.clone(),
                endTarget: c,
                startTime: performance.now(),
                duration: 420
              };
            }
          }

          function rebuildNightAccentLights() {
            while (nightAccentGroup.children.length > 0) {
              nightAccentGroup.remove(nightAccentGroup.children[0]);
            }
            if (!modelRoot) return;
            const lampPositions = [];
            modelRoot.traverse(obj => {
              if (!obj.isMesh) return;
              const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
              const hasEmissive = mats.some(m => m && m.emissive && (m.emissive.r + m.emissive.g + m.emissive.b) > 0.08);
              const nameMatch = /(lamp|window|lantern|glow|light|porch)/i.test(obj.name || '');
              if (hasEmissive || nameMatch) {
                const box = new THREE.Box3().setFromObject(obj);
                if (!box.isEmpty()) {
                  const center = box.getCenter(new THREE.Vector3());
                  lampPositions.push(center);
                }
              }
            });

            // Cluster / cap to at most 6 warm architectural point lights for fast performance
            const maxLights = 6;
            const stride = Math.max(1, Math.floor(lampPositions.length / maxLights));
            for (let i = 0; i < lampPositions.length && nightAccentGroup.children.length < maxLights; i += stride) {
              const p = lampPositions[i];
              const pt = new THREE.PointLight(0xFFB86C, 2.2, Math.max(4.5, modelRadius * 0.8), 1.6);
              pt.position.copy(p).add(new THREE.Vector3(0, 0.15, 0.25));
              nightAccentGroup.add(pt);
            }
            // Add one gentle interior warm core light inside the house center
            const coreLight = new THREE.PointLight(0xFFA958, 2.6, Math.max(6.0, modelRadius * 1.15), 1.5);
            coreLight.position.copy(modelCenter);
            nightAccentGroup.add(coreLight);
            nightAccentGroup.visible = (activeLighting === 'night');
          }

          function applyMaterialMode() {
            if (!modelRoot) return;
            const isClay = activeLighting === 'clay';
            const isNight = activeLighting === 'night';

            modelRoot.traverse(obj => {
              if (!obj.isMesh) return;
              const orig = originalMaterials.get(obj.uuid);
              if (!orig) return;

              if (isClay) {
                clayMaterial.wireframe = wireframeOn;
                obj.material = clayMaterial;
              } else {
                obj.material = orig;
                const mats = Array.isArray(orig) ? orig : [orig];
                const isWindowOrLamp = /(window|win_|glass|lamp|lantern|bulb|glow|light|sign)/i.test(obj.name || '');
                for (const m of mats) {
                  if (!m) continue;
                  m.wireframe = wireframeOn;
                  if (m.emissive) {
                    if (m.userData._origEmissiveHex === undefined) {
                      m.userData._origEmissiveHex = m.emissive.getHex();
                      m.userData._origEmissiveIntensity = m.emissiveIntensity ?? 1.0;
                    }
                    if (isNight) {
                      if (m.userData._origEmissiveHex > 0x050505) {
                        m.emissive.setHex(m.userData._origEmissiveHex);
                        m.emissiveIntensity = Math.max(2.6, (m.userData._origEmissiveIntensity || 1.0) * 2.6);
                      } else if (isWindowOrLamp) {
                        m.emissive.setHex(0xFFBE6E);
                        m.emissiveIntensity = 1.65;
                      }
                    } else {
                      m.emissive.setHex(m.userData._origEmissiveHex);
                      m.emissiveIntensity = m.userData._origEmissiveIntensity;
                    }
                  }
                }
              }
            });
          }

          function setLightingMode(mode) {
            activeLighting = mode;
            document.querySelectorAll('#lighting-group .hud-btn').forEach(b => {
              b.classList.toggle('active', b.dataset.mode === mode);
            });

            const r = Math.max(6, modelRadius * 2.2);
            switch (mode) {
              case 'golden':
                skyUniforms.topColor.value.setHex(0x283A5C);
                skyUniforms.bottomColor.value.setHex(0xF0BC8A);
                scene.background.setHex(0xC99572);
                hemiLight.color.setHex(0xFFE0BC);
                hemiLight.groundColor.setHex(0x4E3D36);
                hemiLight.intensity = 0.62;
                keyLight.color.setHex(0xFFA956);
                keyLight.intensity = 3.25;
                keyLight.position.set(r * 1.15, r * 0.52, r * 0.65);
                fillLight.color.setHex(0x7694C8);
                fillLight.intensity = 0.52;
                groundMat.opacity = 0.34;
                renderer.toneMappingExposure = 1.05;
                scene.environmentIntensity = 0.30;
                gridHelper.material.opacity = 0.24;
                break;

              case 'night':
                skyUniforms.topColor.value.setHex(0x090D18);
                skyUniforms.bottomColor.value.setHex(0x1B263F);
                scene.background.setHex(0x0E1320);
                hemiLight.color.setHex(0x4F6B99);
                hemiLight.groundColor.setHex(0x131722);
                hemiLight.intensity = 0.42;
                keyLight.color.setHex(0x8BB2E8);
                keyLight.intensity = 0.85;
                keyLight.position.set(-r * 0.85, r * 1.25, r * 0.9);
                fillLight.color.setHex(0x3E5A8A);
                fillLight.intensity = 0.35;
                groundMat.opacity = 0.52;
                renderer.toneMappingExposure = 1.12;
                scene.environmentIntensity = 0.14;
                gridHelper.material.opacity = 0.22;
                break;

              case 'clay':
                skyUniforms.topColor.value.setHex(0xD7D4CE);
                skyUniforms.bottomColor.value.setHex(0xECE9E2);
                scene.background.setHex(0xE3E0DA);
                hemiLight.color.setHex(0xFAF8F4);
                hemiLight.groundColor.setHex(0x8D887F);
                hemiLight.intensity = 0.62;
                keyLight.color.setHex(0xFFFDF8);
                keyLight.intensity = 2.45;
                keyLight.position.set(r * 0.85, r * 1.35, r * 0.92);
                fillLight.color.setHex(0xD5DCE6);
                fillLight.intensity = 0.55;
                groundMat.opacity = 0.28;
                renderer.toneMappingExposure = 1.02;
                scene.environmentIntensity = 0.28;
                gridHelper.material.opacity = 0.32;
                break;

              case 'sunny':
              default:
                skyUniforms.topColor.value.setHex(0x88B4DC);
                skyUniforms.bottomColor.value.setHex(0xECF2F8);
                scene.background.setHex(0xDCE6F0);
                hemiLight.color.setHex(0xF5FAFF);
                hemiLight.groundColor.setHex(0x7A7368);
                hemiLight.intensity = 0.88;
                keyLight.color.setHex(0xFFF6E8);
                keyLight.intensity = 2.45;
                keyLight.position.set(r * 0.9, r * 1.45, r * 0.78);
                fillLight.color.setHex(0xC9DCF4);
                fillLight.intensity = 0.65;
                groundMat.opacity = 0.28;
                renderer.toneMappingExposure = 1.08;
                scene.environmentIntensity = 0.42;
                gridHelper.material.opacity = 0.42;
                break;
            }

            nightAccentGroup.visible = (mode === 'night');
            applyMaterialMode();
          }

          function collectRoofTargets(root, bbox) {
            const roofRegex = /(roof|attic|gable|eave|ridge|tile|chimney)/i;
            const tagged = [];
            const taggedSet = new Set();

            function hasTaggedAncestor(obj) {
              let p = obj.parent;
              while (p && p !== root) {
                if (taggedSet.has(p)) return true;
                p = p.parent;
              }
              return false;
            }

            root.traverse(obj => {
              if (obj === root) return;
              if (roofRegex.test(obj.name || '') && !hasTaggedAncestor(obj)) {
                taggedSet.add(obj);
                tagged.push({ obj, baseY: obj.position.y });
              }
            });

            if (tagged.length > 0) {
              return tagged;
            }

            // Height-threshold fallback when model has no named roof* nodes
            const thresholdY = bbox.min.y + (bbox.max.y - bbox.min.y) * 0.62;
            const fallback = [];
            root.traverse(obj => {
              if (!obj.isMesh) return;
              const mb = new THREE.Box3().setFromObject(obj);
              const cy = (mb.min.y + mb.max.y) * 0.5;
              if (cy >= thresholdY) {
                fallback.push({ obj, baseY: obj.position.y });
              }
            });
            return fallback;
          }

          function setRoofLift(pct) {
            const clamped = Math.max(0, Math.min(100, Number(pct) || 0));
            roofLiftFactor = clamped / 100.0;
            const slider = document.getElementById('roof-slider');
            if (slider && Number(slider.value) !== clamped) {
              slider.value = String(clamped);
            }
            document.getElementById('roof-pct').textContent = Math.round(clamped) + '%';
            const liftMeters = roofLiftFactor * Math.max(1.0, modelHeight * 0.52);
            for (const entry of roofTargets) {
              entry.obj.position.y = entry.baseY + liftMeters;
            }
          }

          function clearExistingModel() {
            if (modelRoot) {
              scene.remove(modelRoot);
              modelRoot = null;
            }
            originalMaterials.clear();
            roofTargets = [];
          }

          function finalizeLoadedObject(root, meta) {
            clearExistingModel();
            modelRoot = root;
            scene.add(modelRoot);

            let totalTris = 0;
            let meshCount = 0;
            const matSet = new Set();

            modelRoot.traverse(obj => {
              if (obj.isMesh) {
                meshCount += 1;
                obj.castShadow = true;
                obj.receiveShadow = true;
                if (obj.geometry) {
                  if (obj.geometry.index) {
                    totalTris += obj.geometry.index.count / 3;
                  } else if (obj.geometry.attributes.position) {
                    totalTris += obj.geometry.attributes.position.count / 3;
                  }
                }
                if (!obj.material) {
                  obj.material = new THREE.MeshStandardMaterial({ color: 0xD2CFC8, roughness: 0.72, metalness: 0.05 });
                }
                originalMaterials.set(obj.uuid, obj.material);
                const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
                mats.forEach(m => { if (m) matSet.add(m.uuid); });
              }
            });

            // Auto-center X/Z and place bottom flush at Y=0
            const rawBox = new THREE.Box3().setFromObject(modelRoot);
            if (!rawBox.isEmpty()) {
              const rawCenter = rawBox.getCenter(new THREE.Vector3());
              modelRoot.position.x -= rawCenter.x;
              modelRoot.position.z -= rawCenter.z;
              modelRoot.position.y -= rawBox.min.y;
              modelRoot.updateMatrixWorld(true);
            }

            const box = new THREE.Box3().setFromObject(modelRoot);
            const size = box.getSize(new THREE.Vector3());
            const sphere = box.getBoundingSphere(new THREE.Sphere());
            modelCenter = box.getCenter(new THREE.Vector3());
            modelRadius = Math.max(0.8, sphere.radius);
            modelHeight = Math.max(0.5, size.y);

            // Fit shadow camera frustum tightly to diorama
            const shadowExtent = Math.max(6, modelRadius * 1.75);
            keyLight.shadow.camera.left = -shadowExtent;
            keyLight.shadow.camera.right = shadowExtent;
            keyLight.shadow.camera.top = shadowExtent;
            keyLight.shadow.camera.bottom = -shadowExtent;
            keyLight.shadow.camera.near = 0.5;
            keyLight.shadow.camera.far = shadowExtent * 8;
            keyLight.shadow.camera.updateProjectionMatrix();

            // Resize ground grid proportionally
            scene.remove(gridHelper);
            const gridSize = Math.ceil(Math.max(12, modelRadius * 3.6) / 2) * 2;
            gridHelper = new THREE.GridHelper(gridSize, Math.min(48, Math.max(12, gridSize)), 0x8D959E, 0xC4CBD2);
            gridHelper.position.y = -0.001;
            gridHelper.material.transparent = true;
            gridHelper.material.opacity = 0.40;
            gridHelper.visible = gridOn;
            scene.add(gridHelper);

            roofTargets = collectRoofTargets(modelRoot, box);
            rebuildNightAccentLights();
            setRoofLift(0);
            setLightingMode(activeLighting);
            setCameraPreset('hero', true);

            // Update telemetry HUD
            emptyBanner.classList.add('hidden');
            showError(null);
            document.getElementById('model-title').textContent = meta.name || '3D Diorama';
            document.getElementById('stat-tris').textContent = formatNumber(Math.round(totalTris));
            document.getElementById('stat-parts').textContent = formatNumber(meshCount);
            document.getElementById('stat-mats').textContent = formatNumber(matSet.size);
            document.getElementById('stat-size').textContent = formatBytes(meta.sizeBytes || 0);

            window.__maiaViewerReady = true;
            window.__maiaModelStats = {
              name: meta.name,
              tris: Math.round(totalTris),
              parts: meshCount,
              materials: matSet.size,
              roofNodes: roofTargets.length,
              sizeBytes: meta.sizeBytes || 0
            };
          }

          function base64ToArrayBuffer(b64) {
            const binary = atob(b64);
            const len = binary.length;
            const bytes = new Uint8Array(len);
            for (let i = 0; i < len; i++) {
              bytes[i] = binary.charCodeAt(i);
            }
            return bytes.buffer;
          }

          window.__maiaLoadModel = function(payload) {
            try {
              showError(null);
              const name = payload.name || 'model';
              const ext = (payload.ext || '').toLowerCase();
              const sizeBytes = payload.sizeBytes || 0;
              document.getElementById('model-title').textContent = 'Loading ' + name + '…';

              if (ext === 'glb' || ext === 'gltf') {
                const buffer = base64ToArrayBuffer(payload.base64);
                const loader = new GLTFLoader();
                loader.parse(
                  buffer,
                  '',
                  gltf => finalizeLoadedObject(gltf.scene, { name, sizeBytes }),
                  err => showError('GLB parse failed: ' + (err && err.message ? err.message : String(err)))
                );
              } else if (ext === 'obj') {
                const text = new TextDecoder('utf-8').decode(base64ToArrayBuffer(payload.base64));
                const loader = new OBJLoader();
                const obj = loader.parse(text);
                // Sculta OBJ is Z-up; rotate -90 deg on X so it matches Y-up Three.js studio floor
                obj.rotation.x = -Math.PI / 2;
                finalizeLoadedObject(obj, { name, sizeBytes });
              } else {
                showError('Unsupported 3D format: .' + ext);
              }
            } catch (e) {
              showError('3D viewer error: ' + (e && e.message ? e.message : String(e)));
            }
          };

          // Expose deterministic API for automation / testing / Swift bridge
          window.__maiaSetCamera = (preset, instant) => setCameraPreset(preset, !!instant);
          window.__maiaSetLighting = mode => setLightingMode(mode);
          window.__maiaSetRoofLift = pct => setRoofLift(pct);
          window.__maiaSetWireframe = on => {
            wireframeOn = !!on;
            document.getElementById('btn-wireframe').classList.toggle('active', wireframeOn);
            applyMaterialMode();
          };
          window.__maiaSetGrid = on => {
            gridOn = !!on;
            document.getElementById('btn-grid').classList.toggle('active', gridOn);
            gridHelper.visible = gridOn;
          };

          // Wire UI events
          document.querySelectorAll('#camera-group .hud-btn').forEach(btn => {
            btn.addEventListener('click', () => setCameraPreset(btn.dataset.cam, false));
          });
          document.querySelectorAll('#lighting-group .hud-btn').forEach(btn => {
            btn.addEventListener('click', () => setLightingMode(btn.dataset.mode));
          });
          document.getElementById('roof-slider').addEventListener('input', e => {
            setRoofLift(e.target.value);
          });
          document.getElementById('btn-wireframe').addEventListener('click', () => {
            window.__maiaSetWireframe(!wireframeOn);
          });
          document.getElementById('btn-grid').addEventListener('click', () => {
            window.__maiaSetGrid(!gridOn);
          });
          document.getElementById('btn-reset').addEventListener('click', () => {
            setRoofLift(0);
            setCameraPreset('hero', false);
          });

          window.addEventListener('resize', () => {
            camera.aspect = window.innerWidth / window.innerHeight;
            camera.updateProjectionMatrix();
            renderer.setSize(window.innerWidth, window.innerHeight);
          });

          // Render loop
          function animate(now) {
            requestAnimationFrame(animate);
            if (camAnim) {
              const t = Math.min(1, (now - camAnim.startTime) / camAnim.duration);
              const ease = 1 - Math.pow(1 - t, 3);
              camera.position.lerpVectors(camAnim.startPos, camAnim.endPos, ease);
              controls.target.lerpVectors(camAnim.startTarget, camAnim.endTarget, ease);
              if (t >= 1) camAnim = null;
            }
            controls.update();
            renderer.render(scene, camera);
          }
          requestAnimationFrame(animate);
        })();
        </script>
        </body>
        </html>
        """
    }
}

/// Controller bridging SwiftUI toolbar actions with the offline 3D `WKWebView`.
@Observable @MainActor
final class Studio3DViewerController {
    weak var webView: WKWebView?
    var isLoaded = false
    var loadError: String?
    var lastLoadedSignature: String?

    func pushModel(url: URL, reloadToken: UUID) {
        let signature = "\(url.path)#\(reloadToken.uuidString)"
        guard let webView, isLoaded else { return }
        guard lastLoadedSignature != signature else { return }
        lastLoadedSignature = signature
        loadError = nil

        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent
        do {
            let data = try Data(contentsOf: url)
            let payload: [String: Any] = [
                "name": name,
                "ext": ext,
                "sizeBytes": data.count,
                "base64": data.base64EncodedString(),
            ]
            let jsonData = try JSONSerialization.data(withJSONObject: payload)
            guard let jsonStr = String(data: jsonData, encoding: .utf8) else { return }
            let js = "window.__maiaLoadModel && window.__maiaLoadModel(\(jsonStr));"
            webView.evaluateJavaScript(js) { [weak self] _, error in
                if let error {
                    Task { @MainActor in
                        self?.loadError = error.localizedDescription
                    }
                }
            }
        } catch {
            loadError = "Could not read \(name): \(error.localizedDescription)"
        }
    }

    func forceReload(url: URL) {
        lastLoadedSignature = nil
        pushModel(url: url, reloadToken: UUID())
    }
}

/// Native macOS interactive 3D Diorama Viewer embedded inside the MaiaChat Studio `Preview` tab.
struct Studio3DViewerView: View {
    let modelURL: URL
    let reloadToken: UUID
    let availableModels: [URL]
    let onSelectModel: (URL) -> Void
    let onSwitchToWebPreview: (() -> Void)?

    @ViewState private var controller = Studio3DViewerController()

    private var pairedOBJURL: URL? {
        let stem = modelURL.deletingPathExtension()
        let candidate = stem.appendingPathExtension(modelURL.pathExtension.lowercased() == "glb" ? "obj" : "glb")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(Theme.hairline)

            if let errorText = controller.loadError {
                HStack(spacing: Theme.space2) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.working)
                    Text(errorText)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Retry") {
                        controller.forceReload(url: modelURL)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 6)
                .background(Theme.working.opacity(0.09))
                Divider().overlay(Theme.hairline)
            }

            Studio3DWKWebViewRepresentable(
                modelURL: modelURL,
                reloadToken: reloadToken,
                controller: controller
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.windowBackground)
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Image(systemName: "cube.transparent")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.accent)

            if availableModels.count > 1 {
                Menu {
                    ForEach(availableModels, id: \.path) { candidate in
                        Button {
                            onSelectModel(candidate)
                        } label: {
                            HStack {
                                Text(candidate.lastPathComponent)
                                if candidate.path == modelURL.path {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(modelURL.lastPathComponent)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            } else {
                Text(modelURL.lastPathComponent)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
            }

            Text(modelURL.pathExtension.uppercased())
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.textMuted)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: 4))

            Spacer(minLength: 4)

            if let onSwitchToWebPreview {
                Button {
                    onSwitchToWebPreview()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "globe")
                            .font(.system(size: 10.5))
                        Text("Web")
                            .font(.system(size: 11))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Switch to Web Preview")
            }

            Button {
                controller.forceReload(url: modelURL)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Reload 3D mesh from disk")

            Menu {
                Button("Reveal \(modelURL.lastPathComponent) in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([modelURL])
                }
                if let paired = pairedOBJURL {
                    Button("Reveal \(paired.lastPathComponent) in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([paired])
                    }
                    Button("Reveal both .glb and .obj in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([modelURL, paired])
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 10.5))
                    Text("Finder")
                        .font(.system(size: 11))
                }
            } primaryAction: {
                if let paired = pairedOBJURL {
                    NSWorkspace.shared.activateFileViewerSelecting([modelURL, paired])
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting([modelURL])
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Reveal exported 3D files in Finder")
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 7)
        .background(Theme.cardBackground)
    }
}

private struct Studio3DWKWebViewRepresentable: NSViewRepresentable {
    let modelURL: URL
    let reloadToken: UUID
    let controller: Studio3DViewerController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        controller.webView = webView
        context.coordinator.pendingURL = modelURL
        context.coordinator.pendingToken = reloadToken

        if let bundleJS = Studio3DViewerHTMLBuilder.loadBundledThreeJS() {
            let html = Studio3DViewerHTMLBuilder.buildHTML(
                viewerBundleJS: bundleJS,
                initialModelName: modelURL.lastPathComponent
            )
            webView.loadHTMLString(html, baseURL: nil)
        } else {
            controller.loadError = "Offline Three.js viewer_bundle.js resource not found."
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        controller.webView = webView
        context.coordinator.pendingURL = modelURL
        context.coordinator.pendingToken = reloadToken
        if controller.isLoaded {
            controller.pushModel(url: modelURL, reloadToken: reloadToken)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let controller: Studio3DViewerController
        var pendingURL: URL?
        var pendingToken = UUID()

        init(controller: Studio3DViewerController) {
            self.controller = controller
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let url = pendingURL
            let token = pendingToken
            Task { @MainActor in
                controller.isLoaded = true
                if let url {
                    controller.pushModel(url: url, reloadToken: token)
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                controller.loadError = error.localizedDescription
            }
        }
    }
}
