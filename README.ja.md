# D3D12LookDevPT

ドキュメント: [English](README.md) / 日本語

D3D12LookDevPT は、Direct3D 12 / DXR ベースの LookDev 用パストレーシング環境です。ラスタライズは swapchain への表示コピーと ImGui UI に限定しています。Interactive profile は時間再構成を含む DXR pipeline でシーンを描画し、`reference_still` を選択すると clamp しない高 SPP の Baseline MIS progressive path が別系統として設定されます。

本プロジェクトは、OpenAI Codex および GPT-5.6 Sol を活用して開発を進めています。

## プレビュー

![Bistro Exterior を描画し、Diagnostics / Stats に interactive_game profile、要求・実効 NRD REBLUR、secondary shading rate、GPU timing、frame/history VRAM を表示した D3D12LookDevPT](images/screenshot007-bistro-exterior-quality-diagnostics.png)

![Bistro Interior を ReSTIR GI + DI で描画し、ReSTIR panel に RTXDI DI active と indirect lighting の Baseline PT fallback を表示した D3D12LookDevPT](images/screenshot008-bistro-interior-rtxdi-status.png)

上の screenshot は local test asset として配置した Bistro Exterior / Bistro Interior scene を使っています。大きな scene asset は repository に含めない方針です。配置方法は [アセットの配置](docs/assets.ja.md) を参照してください。

## 主な機能

- Direct3D 12 Agility SDK と DXC を NuGet から利用。
- Assimp による static mesh の glTF / GLB / FBX / OBJ 読み込み。
- DirectXTex による PNG / JPEG / BMP / TGA / DDS / HDR テクスチャ読み込み。
- base color、normal、roughness、metallic、occlusion、emissive、alpha mask を扱う PBR material と texture override、material variant、preset。
- DXR BLAS / TLAS、shader table、reference 用 progressive accumulation、SurfaceGuides、lobe 別 lighting signal、debug view、HDR TAA、contrast-adaptive sharpen。
- optional NVIDIA NRD REBLUR / RELAX backend。NRD static library と shader を source build し、Diffuse / Specular radiance と hit distance、validation view、D3D12 dispatch を統合しています。SDK または runtime evaluation が利用できない場合は internal denoiser へ fallback します。
- optional NVIDIA RTXDI v3.0.0 ReSTIR DI backend。sample identity を持つ packed reservoir、検証付き temporal / spatial resampling、現在 surface での visibility / shading まで実装し、ReSTIR GI / PT は Baseline PT へ明示的に fallback します。
- optional NVIDIA Streamline / DLSS Ray Reconstruction runtime probe。Streamline の load / device 登録、support、推奨解像度までは取得しますが、frame ごとの resource tag / evaluation は未統合です。選択時の実描画は現在 internal denoiser へ fallback します。
- `.lookdevpt.json` による project 保存。
- UI と同じ action layer を使う localhost MCP server。

## レンダリング pipeline と backend の実装状況

通常の Interactive Beauty は次の順序で処理します。

```text
DXR path tracing + SurfaceGuides
  -> 利用可能かつ選択時は RTXDI ReSTIR DI
  -> Diffuse / Specular / Emission-Sky signal
  -> NRD REBLUR / RELAX、internal fallback、または Off
  -> HDR TAA + sharpen
  -> tone map
```

各段階が必要な理由、1 pixel の ray 経路、Surface Guides と history の流れ、実装コードの読み方は [レンダリングパイプライン学習ガイド](docs/rendering-pipeline.ja.md) で図解しています。

`reference_still` を選択すると、Baseline MIS、Russian roulette、clamp しない float32 accumulation、tone mapping が設定されます。最終出力には RTXDI、contribution compression、denoiser、Final TAA を適用しません。

保存済み project との互換性のため 4 つの render mode 名を維持していますが、現在の実効処理は次のとおりです。

| Render mode | RTXDI DI が利用可能な場合の実効処理 | RTXDI なし |
|---|---|---|
| `Baseline PT` | Baseline の direct / indirect MIS | 同じ |
| `ReSTIR DI` | RTXDI DI + Baseline indirect | Baseline PT fallback |
| `ReSTIR GI` | Baseline direct / indirect。RTXDI ReSTIR GI/PT は未統合 | Baseline PT fallback |
| `ReSTIR GI + DI` | RTXDI DI + Baseline indirect。RTXDI ReSTIR GI/PT は未統合 | Baseline PT fallback |

現在版には、安定性と性能のために以下を実装しています。

- `FrameState` の revision と history domain 別 invalidation。通常の camera 移動では再投影 history を維持し、camera cut、projection / resize、geometry 変更では影響する domain だけを reset します。
- SurfaceGuide 3 枚と identity の固定 A/B descriptor table。frame parity で current / previous resource を切り替え、frame 終端の 4 枚分の history copy を行いません。
- ReSTIR DI を 2 dispatch に融合。Pass A は candidate generation と temporal reuse を scratch への 1 回の書き込みにまとめ、Pass B は適応 spatial reuse、visibility、shading、次 frame history の直接書き込みを行います。物理 reservoir は 2 本で、frame ごとの reservoir publish copy はありません。
- path payload は 32 byte、shadow payload は別の 12 byte です。material shading は RayGen 側で行い、material feature bit により存在しない texture sample を省略し、packed ORM は 1 回だけ sample します。非 alpha の BLAS geometry は opaque として AnyHit を回避します。
- dimension を固定した Owen-scrambled Sobol、ray cone による texture LOD、Diffuse / Specular / Emission の信号分離、denoiser 用 secondary hit distance。
- 3 個の FrameContext。CPU wait は in-flight context の再利用時と明示同期時だけ行い、benchmark では fence による throttling と renderer-active CPU 時間を分けて記録します。
- 通常の NRD Beauty path では Final HDR TAA が NRD の Diffuse / Specular 出力から直接 HDR を再構築し、独立した全画面 NRD Composite dispatch を省略します。debug view、quality 計測、TAA OFF では検証可能な従来 Composite path を維持します。

Primary Visibility はまだ独立 pass ではなく path tracing RayGen 内で生成します。Secondary one-light MIS、BLAS compaction、実 ray / AnyHit traversal counter、RTXDI ReSTIR GI/PT、DLSS-RR の frame evaluation は未実装です。

## Quality profile と project schema

Project schema v2 は renderer policy を `quality` に保存します。同じ object を MCP の `lookdevpt.set_quality` に渡せます。現時点では、これらの profile 設定専用の ImGui editor はありません。

```json
{
  "schemaVersion": 2,
  "mode": "ReSTIR GI + DI",
  "quality": {
    "qualityProfile": "interactive_game",
    "restirBackend": "rtxdi",
    "secondaryShadingRate": "auto",
    "rayBudget": {
      "movingSpp": 1,
      "movingBounces": 2,
      "staticBaseSpp": 1,
      "staticMaxSpp": 2,
      "staticBounces": 4,
      "settleFrames": 8,
      "targetGpuMs": 14.5
    },
    "finalTaa": true,
    "sharpenStrength": 0.15,
    "referenceSpp": 4096
  }
}
```

- `interactive_game`: REBLUR、時間再構成、adaptive sampling、moving / static ray budget を使用します。
- `sharp_preview`: RELAX を選択し、secondary transport は常に full-rate です。
- `reference_still`: 選択時に Baseline PT、denoiser Off、Final TAA Off、full-rate secondary transport、`referenceSpp` までの蓄積を設定します。path-tracing control は選択後も編集できるため、その後に変更した場合は reference capture 前に profile を選び直すか設定を確認してください。
- `secondaryShadingRate`: `auto`、`full`、`adaptive_half` を受理します。Interactive の `auto` は budget 超過が続いた場合、追加 sample quota、bounce budget の順に削減してから checkerboard secondary transport を有効にします。history 不正 / disocclusion、alpha / coverage、低 roughness、reactive pixel は full-rate へ昇格します。Interactive 以外は `full` に強制されます。

未指定の quality member は既定値を維持するため、旧 project も読み込めます。Schema v1 の `denoise.spatialIterations` は 1 回の移行期間だけ受理して `atrousPasses` へ変換し、新しく保存する schema v2 project は `atrousPasses` だけを書き込みます。Interactive / Reference の例は [`projects/`](projects/) にあります。

## セットアップ

この repository では `ThirdParty` を submodule として管理しています。clone 後に submodule を初期化してください。

```powershell
git clone https://github.com/shaderjp/D3D12LookDevPT.git
cd D3D12LookDevPT
git submodule update --init --recursive --depth 1
```

local setup の不足確認には setup checker を使えます。

```powershell
.\Scripts\CheckSetup.ps1
```

DLSS を厳密に確認する場合は `.\Scripts\CheckSetup.ps1 -CheckDLSS`、NRD は `-CheckNRD`、RTXDI は `-CheckRTXDI` を使います。NRD と DLSS は build 時に既定で有効ですが、`/p:EnableNRD=false` と `/p:EnableDLSS=false` で外せます。RTXDI は既定で無効で、ReSTIR DI を有効にする場合は MSBuild へ `/p:EnableRTXDI=true` を渡します。固定した SDK がない場合は warning を出して Baseline PT fallback を build します。ReSTIR GI / PT は引き続き明示 fallback です。詳細は [RTXDI optional ReSTIR DI](docs/rtxdi.ja.md)、[NRD backend](docs/nrd.ja.md)、[DLSS Ray Reconstruction](docs/dlss.ja.md) を参照してください。

`ThirdParty` の実体は repository 本体には含めません。必要な依存は以下です。

- `ThirdParty/imgui`: ImGui docking branch
- `ThirdParty/assimp`: Assimp
- `ThirdParty/DirectXTex`: DirectXTex
- `ThirdParty/Streamline`: NVIDIA Streamline SDK。DLSS を使わない build では `/p:EnableDLSS=false` で不要化できます。
- `ThirdParty/DLSS`: NVIDIA DLSS SDK。DLSS runtime の扱いは [Optional DLSS Ray Reconstruction](docs/dlss.ja.md) を参照してください。
- `ThirdParty/NRD`: NVIDIA Real-Time Denoisers。NRD を使わない build では `/p:EnableNRD=false` で不要化できます。詳細は [Optional NVIDIA NRD Backend](docs/nrd.ja.md) を参照してください。
- `ThirdParty/RTXDI`: NVIDIA RTXDI SDK v3.0.0（commit `274141af082050c9d0ad6e01a2e591d0d66b7955`）。nested `Libraries/Rtxdi` runtimeを含めてrecursiveに初期化します。

## 大きなアセット

Bistro などの大きなテストアセットは repository で管理しません。容量が大きく、通常の GitHub repository には向かないため、利用者側で別途ダウンロードして配置してください。詳しくは [アセットの配置](docs/assets.ja.md) を参照してください。

例:

```text
D3D12LookDevPT/
  Bistro_v5_2/
    BistroExterior.fbx
    Textures/
```

`Bistro_v5_2/` は `.gitignore` 済みです。

## ビルド

Visual Studio 2022:

```powershell
& "C:\Program Files\Microsoft Visual Studio\2022\Community\MSBuild\Current\Bin\amd64\MSBuild.exe" .\D3D12LookDevPT.sln /m /p:Configuration=Debug /p:Platform=x64
```

Visual Studio 2026 Insiders:

```powershell
& "C:\Program Files\Microsoft Visual Studio\18\Insiders\MSBuild\Current\Bin\amd64\MSBuild.exe" .\D3D12LookDevPT.sln /m /p:Configuration=Debug /p:Platform=x64
```

project は VS 2026 では `v145`、それ以外では `v143` を選ぶ設定です。Assimp、DirectXTex、NRD 有効時の NRD static library は `BuildThirdParty.ps1` からビルドされます。

この checkout で確認済み:

- VS 2022 `v143`: Debug x64 / Release x64
- MCP HTTP smoke test: initialize、tools/list、get_stats、resources/read、set_view、capture_viewport

この環境には VS 2026 が入っていないため、`v145` は未確認です。

## 起動

何も読み込まない場合は preview cube で起動します。

```powershell
.\Bin\x64\Debug\D3D12LookDevPT.exe
```

起動時に scene や environment を指定できます。

```powershell
.\Bin\x64\Debug\D3D12LookDevPT.exe --scene .\Bistro_v5_2\BistroExterior.fbx
.\Bin\x64\Debug\D3D12LookDevPT.exe --environment .\Bistro_v5_2\san_giuseppe_bridge_4k.hdr
```

毎回同じ scene を読み込む場合は、初期シーン設定を使えます。`Project > Save Startup Settings` を実行すると `%APPDATA%\D3D12LookDevPT\startup.json` に現在の project / scene / environment が保存され、次回起動時に自動で読み込まれます。無効化する場合は `Project > Clear Startup Settings` を使います。

手で書く場合の例:

```json
{
  "version": 1,
  "enabled": true,
  "baseDirectory": "C:/Projects/D3D12LookDevPT",
  "projectPath": "",
  "scenePath": "Bistro_v5_2/BistroExterior.fbx",
  "environmentPath": "Bistro_v5_2/san_giuseppe_bridge_4k.hdr",
  "environmentEnabled": true
}
```

`projectPath` がある場合は project を優先し、失敗した場合だけ `scenePath` を fallback として使います。相対パスは `baseDirectory` から解決され、`baseDirectory` が空なら startup JSON の場所から解決されます。別の設定ファイルを使う場合は `--startup-config path`、一時的に上書きする場合は `--project` / `--scene` / `--environment` を指定できます。

load diagnostics は `%TEMP%\D3D12LookDevPT.log` に追記されます。

## 再現可能なベンチマーク

固定 1/60 秒 timestep、camera path、seed を使い、pass 別 GPU/CPU 時間と再現可能な frame artifact を出力できます。

```powershell
.\Bin\x64\Release\D3D12LookDevPT.exe --project .\projects\benchmark_interactive.lookdevpt.json --benchmark --benchmark-kind performance --camera-path .\benchmarks\bistro_exterior_stability.camera.json --frames 300 --warmup 120 --seed 1 --output .\benchmark-output\performance
```

`--benchmark-kind` は `performance`、`quality`、`combined`（互換性のための既定値）を受理します。

- `performance`: 全解像度の quality-counter pass を省き、公式 frame-time gate の対象になる唯一の kind です。
- `quality`: tile 単位の history rejection、contribution energy、disocclusion、TAA acceptance、finite-value 診断を有効にします。
- `combined`: 従来の一体型出力を維持しますが、診断処理を含むため分離した performance gate には不適格です。

`--capture-every N` を追加すると計測 frame の LDR / HDR 連番を保存し、さらに `--capture-aovs` を付けると SurfaceGuides と lighting signal も保存します。`--capture-aovs` は `--capture-every` と組み合わせる必要があります。出力 directory には `frames.csv`、`summary.json`、`artifacts.json`、`quality_analysis.json`、最終または指定間隔の image artifact が生成されます。

GPU timestamp は Path Trace、ReSTIR candidate / temporal / spatial / shade / publish、denoise prepare / core / composite、Final TAA、quality counter、history publish、copy、UI に分割しています。ReSTIR の実 dispatch は 2 本に融合しているため、Pass A の時間は candidate、Pass B の時間は spatial に計上され、互換 metric として残す temporal / shade / publish はほぼ 0 になります。CPU は update、MCP、UI 構築、command recording、Present、NRD recording、benchmark 集計、fence wait を分離します。現在の ray 数 metric は解像度、SPP、bounce budget、active secondary rate から求める推定値で、hardware traversal / AnyHit の実 counter ではありません。

公式 gate は RTX 4070、1920 x 1080、warmup 120 frame 以上、計測 300 frame 以上の独立した `performance` run を対象とし、遅延 GPU timestamp の submission 対応、Interactive Beauty、規定 ray budget、active NRD REBLUR、active RTXDI GI + DI、GPU p95 16.7 ms 以下、p99 20 ms 以下、renderer-active CPU p95 4 ms 以下、frame / history resource 512 MiB 以下を要求します。RTXDI GI/PT はまだ未統合なので、RTXDI DI が動作していても combined backend の最終 gate は意図的に不適格のままです。DI 単体の結果は A/B 比較には利用できます。連番 capture、3-run 自動実行、backend matrix、temporal CV 解析は [benchmark path と解析](benchmarks/README.md) を参照してください。

## UI

初期解像度は 1920 x 1080 です。ImGui docking を有効にしており、初回フレームで以下の panel を配置します。

- `Viewport`
- `Scene`
- `Material`
- `Lighting`
- `Path Tracing`
- `ReSTIR`
- `Denoise`
- `Diagnostics / Stats`
- `MCP Server`

UI は 18 px の default font と拡大済み spacing を使います。`Material` panel は `Properties`、`Textures`、`Variants`、`Presets` の tab 構成で、PBR factor、texture slot override、A/B 比較 snapshot、user preset、material focus 表示を操作できます。表示解像度を変更すると、DXGI swapchain、RTV、DXR output、accumulation、reservoir、denoise resource をまとめて resize します。

`Window` menu では各 panel を個別に ON / OFF でき、`Show All Panels` ですべて再表示、`Reset Default Layout` で全 panel の再表示と既定 docking 配置の再構築を行えます。`Render Only Mode` または `F10` を使うと ImGui の menu / panel と GPU UI draw を停止し、DXR 出力を client area 全体へ表示します。もう一度 `F10` を押すと UI に戻ります。

`Diagnostics / Stats` は Path Trace、ReSTIR、Denoise、Copy、UI の集約 GPU 時間、frame / history VRAM、active denoiser、history 状態、実効 secondary shading rate を表示します。閉じた panel の内容は構築せず、scene / material usage count は毎 frame 再走査せず cache します。詳細な stage 別時間は benchmark output に記録されます。

WASD / QE / Shift による camera 移動は、D3D12LookDevPT の window が foreground のときだけ有効です。XInput 対応 gamepad も自動検出され、Render Only Mode を含めて左 stick で移動、右 stick で視点操作、LT / RT で下降 / 上昇、左 stick 押し込みまたは RB で高速移動できます。接続直後から標準の zero-centered XInput range と radial deadzone で操作できます。`Scene` panel には接続状態、有効化、視点速度、Y 軸反転、`Recalibrate Gamepad Neutral`、`Use Standard Center` を表示します。標準 deadzone を超える特殊な drift がある場合のみ、両 stick を離して再 calibration してください。誤った位置を中心として登録した場合は `Use Standard Center` で解除できます。trigger には threshold を適用し、keyboard / mouse と併用できます。

## MCP Server

`MCP Server` panel から localhost MCP endpoint を起動できます。server は default disabled です。

- Endpoint: `http://127.0.0.1:<port>/mcp`
- Default port: `8777`
- Token: `%APPDATA%\D3D12LookDevPT\settings.json` に保存
- Access mode: `Read Only`、`Confirm Mutations`、`Allow Mutations`

MCP request は server thread から D3D12 / ImGui state に直接触れません。mutation は main thread queue に積まれ、`OnUpdate()` の安全なタイミングで実行されます。

MCP では project save/load、camera fitting、display resolution 変更、quality profile、reset tools、debug-view capture pack、material texture / variant / color management 操作、capture resources、prompts も使えます。server 停止中は snapshot を再生成せず、起動中は動的 state を最大 30 Hz、stats を 10 Hz、material / project catalog を revision 変更時だけ更新します。VS Code 設定、JSON-RPC 例、tools/resources/prompts、MCP 経由の camera / denoise 操作 screenshot、troubleshooting は [MCP サーバー詳細](docs/mcp.ja.md) を参照してください。

起動時に MCP server を明示的に start することもできます。

```powershell
.\Bin\x64\Debug\D3D12LookDevPT.exe --mcp-server --mcp-port 8777 --mcp-token <token> --mcp-access confirm_mutations
```

主な MCP tools:

- `lookdevpt.get_stats`
- `lookdevpt.get_state`
- `lookdevpt.list_materials`
- `lookdevpt.list_debug_views`
- `lookdevpt.list_render_modes`
- `lookdevpt.get_diagnostics`
- `lookdevpt.capture_viewport`
- `lookdevpt.capture_debug_pack`
- `lookdevpt.validate_action`
- `lookdevpt.run_actions`
- `lookdevpt.fit_camera_to_scene`
- `lookdevpt.set_display_resolution`
- `lookdevpt.load_project`
- `lookdevpt.save_project_as`
- `lookdevpt.set_scene`
- `lookdevpt.set_camera`
- `lookdevpt.set_quality`
- `lookdevpt.set_material`
- `lookdevpt.set_material_texture`
- `lookdevpt.reset_material`
- `lookdevpt.save_material_variant`
- `lookdevpt.apply_material_variant`
- `lookdevpt.delete_material_variant`
- `lookdevpt.set_material_view`
- `lookdevpt.set_color_management`
- `lookdevpt.set_lighting`
- `lookdevpt.set_path_tracing`
- `lookdevpt.set_restir`
- `lookdevpt.set_denoise`
- `lookdevpt.set_view`

## Action Layer

UI と MCP は同じ action layer を通します。

```cpp
D3D12PathTracingBackend::ApplyAction(method, params, diagnostics, validateOnly)
```

対応 action:

- `set_scene`
- `set_camera`
- `set_quality`
- `set_material`
- `set_material_texture`
- `reset_material`
- `save_material_variant`
- `apply_material_variant`
- `delete_material_variant`
- `set_material_view`
- `set_color_management`
- `set_lighting`
- `set_path_tracing`
- `set_restir`
- `set_denoise`
- `set_view`

`validateOnly=true` の場合は状態を変更せず validation だけ行います。MCP の `Confirm Mutations` mode では、mutation request が ImGui の `MCP Server` panel に承認待ちとして表示されます。

## 現在の制限

- v1 は static mesh 向けです。animation、skinning、morph target は対象外です。
- Primary Visibility の独立 pass、compact secondary work list / ExecuteIndirect、secondary one-light MIS、BLAS compaction、実 ray / AnyHit counter は未実装です。
- RTXDI は ReSTIR DI までです。`ReSTIR GI` は Baseline PT、`ReSTIR GI + DI` の indirect は Baseline PT へ fallback します。
- DLSS Ray Reconstruction は runtime capability probe までで、per-frame evaluation は未実装です。選択中も active backend は internal denoiser です。
- shader editing、procedural scene editing、remote MCP bind、TLS、OAuth は未実装です。
- 大きな scene asset は repository に含めません。
- FBX material は Assimp から取得できる範囲で PBR / legacy 値を best effort 変換します。

## メモ

最初は preview cube で renderer を確認できます。scene を読み込む場合は `Project > Open Scene...`、HDRI / environment texture を読み込む場合は `Project > Open Environment...` を使ってください。
