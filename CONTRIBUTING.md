# Contributing to ryzenadj-guard

Contributions are welcome — especially tested laptop presets under `presets/`, diagnostic improvements, and documentation updates!

## Coding Conventions

1. **PowerShell 5.1 + 7+ Compatibility**:
   - Every `.ps1` and `.psm1` file must run cleanly on both Windows PowerShell 5.1 (`powershell.exe`) and PowerShell 7+ (`pwsh`).
   - Avoid PowerShell 7-only operators (`??`, `?:`, `&&`, `||`) and `Start-ThreadJob`.
2. **Pure ASCII in `.ps1` / `.psm1`**:
   - Windows PowerShell 5.1 reads BOM-less UTF-8 scripts using the legacy ANSI code page (e.g. GBK on zh-CN Windows), which breaks non-ASCII strings.
   - Keep all `.ps1` and `.psm1` files strictly 7-bit ASCII (enforced by `tests/Run-Tests.ps1`).
3. **No Third-Party Binaries**:
   - Never commit `ryzenadj.exe`, `libryzenadj.dll`, `WinRing0x64.*`, `inpoutx64.dll`, or other binaries.
4. **No Personal Data**:
   - Sanitize local paths, hostnames, usernames, and Windows SIDs before committing.

## Submitting a Laptop Preset

1. Add a JSON file under `presets/<vendor>-<model>-<cpu>.json` following `config/config.example.json`.
2. Include a brief comment in your PR describing the laptop model, CPU/GPU, cooling headroom, and observed peak temperatures under load.
3. Run the automated test suite locally:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1
   ```
