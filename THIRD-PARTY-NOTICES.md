# Third-Party Notices

`ryzenadj-guard` does **not** bundle or redistribute any third-party binaries or source code.
At runtime, it integrates with external tools that users install separately on their own machines:

## RyzenAdj
- **Project**: [FlyGoat/RyzenAdj](https://github.com/FlyGoat/RyzenAdj)
- **License**: LGPL-3.0-or-later
- **Usage**: Users install RyzenAdj independently (recommended via `scoop install ryzenadj` or official GitHub releases). `ryzenadj-guard` dynamically loads the user's locally installed `libryzenadj.dll` via its public C ABI (`ryzenadj.h`) and invokes `ryzenadj.exe` as an external CLI process for readback/one-shot verification.

## Optional Hardware Telemetry & Companion Tools
- **LibreHardwareMonitor**: [LibreHardwareMonitor/LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor) (MPL-2.0) — optional WMI sensor provider (`root/LibreHardwareMonitor`).
- **OpenHardwareMonitor**: [openhardwaremonitor/openhardwaremonitor](https://github.com/openhardwaremonitor/openhardwaremonitor) (MPL-2.0) — optional WMI sensor provider (`root/OpenHardwareMonitor`).
- **Lenovo Legion Toolkit**: [BartoszCichecki/LenovoLegionToolkit](https://github.com/BartoszCichecki/LenovoLegionToolkit) (MIT) — optionally referenced in documentation for Legion thermal mode management.
- **NVIDIA `nvidia-smi`**: Part of NVIDIA display drivers — optionally invoked by `diagnostics/Measure-GameBottleneck.ps1` when present.
