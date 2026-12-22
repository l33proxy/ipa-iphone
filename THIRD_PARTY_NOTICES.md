# Third-party notices

RoutePilot’s original code is GPL-3.0. The source distribution contains the source, test code, pinned build inputs and build scripts required for RoutePilot.

- **idevice v0.1.68** by Jackson Coxson, MIT. RoutePilot links the published IDevice XCFramework on iOS. [Corresponding library source and Cargo lock](https://github.com/jkcoxson/idevice/tree/v0.1.68). See [IDEVICE_LICENSES.md](docs/IDEVICE_LICENSES.md) for the original LocSim license inventory for this exact binary version and the bundled notices. LocSim is copyright © 2026 rockykln, MIT. Its license is reproduced in [LOCSIM_LICENSE](docs/LOCSIM_LICENSE).
- **pymobiledevice3 11.80.1**, GPL-3.0. The Windows setup script installs the separate upstream PyPI runtime with a hash-locked dependency list. [Source distribution and license metadata](https://pypi.org/project/pymobiledevice3/11.80.1/#files).
- **idevice_pair v1.2.0** is downloaded separately by the Windows setup script. [Upstream project and source](https://github.com/jkcoxson/idevice_pair/tree/v1.2.0).
- **CPython 3.12.16** and **Tcl/Tk** are included in the Windows executable; their respective PSF and Tcl/Tk license texts accompany the binary in the Windows bundle. [CPython license](https://docs.python.org/3/license.html) and [Tcl/Tk license information](https://www.tcl-lang.org/software/tcltk/license.html).
- **PyInstaller 6.21.0** is used to package the Windows UI. Its bootloader has the upstream exception described in the [PyInstaller license](https://pyinstaller.org/en/stable/license.html). **Pillow 13.0.0** generates the icon at build time and is not linked into the application.
- **XcodeGen 2.46.0** is an MIT-licensed build tool. [Source and license](https://github.com/yonaskolb/XcodeGen/tree/2.46.0).
- **SideStore, LocalDevVPN, iloader** and **Apple drivers** are installed separately. Use their upstream documentation. [SideStore documentation](https://docs.sidestore.io/).
