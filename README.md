# BMS I2C IP verification

The source, UVM 1.2 environment, RTL prechecks, scripts, and design guide are in
[`TB_UVM/`](TB_UVM/README.md). Start with that README.

On Windows with QuestaSim installed, open Command Prompt in `TB_UVM` and run:

```bat
run_windows.bat
```

This compiles the RTL and UVM testbench, then runs `i2c_smoke_test`. See
[`TB_UVM/docs/08_questa_windows.md`](TB_UVM/docs/08_questa_windows.md) for
setup, regression, coverage, and troubleshooting instructions. GitHub Actions runs
static checks and the Icarus RTL-only prechecks; it does not replace licensed
Questa/VCS UVM sign-off.
