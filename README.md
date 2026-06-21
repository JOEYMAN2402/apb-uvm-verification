# APB Slave Verification using UVM

A SystemVerilog/UVM-based verification environment for an APB (Advanced Peripheral
Bus) slave register block, built to demonstrate a complete, industry-style
verification methodology — directed stimulus, a self-checking scoreboard, and
proper separation between driving and observing the bus.

## Overview

| | |
|---|---|
| **DUT** | APB slave with 4 memory-mapped registers (2 RW, 1 read-only, 1 read-increments) |
| **Methodology** | UVM 1.2 |
| **Simulator** | Aldec Riviera-PRO (via EDA Playground) |
| **Result** | 2 PASS, 0 FAIL, 0 UVM_ERROR |

## Architecture

```
apb_basic_test
  └── apb_env
        ├── apb_agent
        │     ├── apb_sequencer
        │     ├── apb_driver    (drives the bus only)
        │     └── apb_monitor   (observes the bus, broadcasts via analysis port)
        └── apb_scoreboard      (subscribes to monitor, checks independently)
```

- **Driver** converts `apb_transaction` sequence items into pin-level APB protocol
  activity (PSEL, PENABLE, PWRITE, PADDR, PWDATA, PRDATA), implementing the APB
  two-phase SETUP/ACCESS timing.
- **Monitor** passively watches the same interface, independently detects when a
  transaction completes, and broadcasts it through a `uvm_analysis_port` —
  decoupled from the driver entirely.
- **Scoreboard** extends `uvm_subscriber`, receiving transactions via the analysis
  port rather than being called directly. It keeps its own shadow model of
  register contents and flags any mismatch with `uvm_error`.

## Register map

| Address | Register | Behavior |
|---|---|---|
| 0x0 | REG0 | Read/write |
| 0x1 | REG1 | Read/write |
| 0x2 | STATUS | Read-only — writes are silently ignored |
| 0x3 | COUNTER | Increments on every read |

The read-only and read-increment registers were included deliberately, so the
testbench has to verify real protocol behavior (a write being correctly ignored)
rather than just a trivial write-then-read-back.

## Repository structure

```
├── rtl/
│   └── apb_slave.v          # DUT
├── tb/
│   └── apb_tb_top.sv        # Full UVM environment + top-level module
├── docs/
│   └── waveform.png         # Annotated simulation waveform
└── README.md
```

## Key verification features
- [x] Directed test: write/read-back on REG0
- [x] Negative test: write attempt to read-only STATUS register, verified ignored
- [x] Self-checking scoreboard with independent reference model (no manual
      waveform inspection needed to determine pass/fail)
- [x] Clean separation of driver (stimulus) and monitor (checking), connected via
      a TLM analysis port — not a direct function call
- [x] Proper UVM phasing throughout (`build_phase`, `connect_phase`, `run_phase`),
      launched via `run_test()`

## Results

```
UVM_INFO [SCOREBOARD] PASS: addr=0 expected=0xa5a5a5a5 got=0xa5a5a5a5
UVM_INFO [SCOREBOARD] Write to read-only STATUS register attempted (expected to be ignored)
UVM_INFO [SCOREBOARD] PASS: addr=2 expected=0xcafe1234 got=0xcafe1234
UVM_INFO [SCOREBOARD] Final result: 2 PASS, 0 FAIL

** Report counts by severity
UVM_INFO    :    7
UVM_WARNING :    0
UVM_ERROR   :    0
UVM_FATAL   :    0
```

### Waveform

![Waveform](docs/waveform.png)

The waveform confirms: a write of `0xA5A5A5A5` to REG0 is correctly read back, and
an attempted write of `0xFFFFFFFF` to the read-only STATUS register is correctly
ignored — the subsequent read still returns the fixed value `0xCAFE1234`.

## Challenges and how I solved them

**Null pointer crash from skipping UVM phasing.** My first working version
manually created the sequencer and driver and connected them by hand, bypassing
`uvm_env`/`uvm_test`/`run_test()`. It compiled cleanly but crashed at runtime with
a null pointer inside `uvm_sqr_connections.svh` the moment a sequence tried to
start on the sequencer. The root cause: starting a sequence depends on internal
sequencer state that only gets initialized correctly when objects are built and
connected through UVM's actual phasing system. I refactored to a proper
`uvm_agent` → `uvm_env` → `uvm_test` structure launched via `run_test()`, which
fixed it — and clarified for me why phasing exists at all, rather than just being
boilerplate.

**Pure virtual method signature mismatch on `uvm_subscriber`.** When I converted
the scoreboard to receive transactions via a `uvm_analysis_port` instead of a
direct function call, I extended `uvm_subscriber#(apb_transaction)` and
implemented `write()` — but the simulator rejected it as an invalid override.
The base class declares `write` as `pure virtual`, and on Riviera-PRO this
required matching the override signature precisely (no redundant `virtual`
keyword, parameter name matched to the base declaration). Tracking this down
meant reading the actual UVM-1.2 source for `uvm_subscriber` rather than guessing
— a useful reminder that "should work" isn't the same as checking the actual base
class definition.

## What I learned

Splitting the driver and monitor — rather than having the driver report results
directly — was the part of this project that actually clarified *why* UVM is
structured the way it is. A monitor that only observes (and never drives) means
the same bus activity could be watched by multiple independent components (a
scoreboard here, but just as easily a coverage collector) without the driver
needing to know any of them exist. That decoupling, enforced through the
`uvm_analysis_port`/`uvm_subscriber` pattern, is the core idea I'll carry into
more complex verification environments.

## How to run

This was developed and run on [EDA Playground](https://www.edaplayground.com)
using Aldec Riviera-PRO with UVM 1.2 enabled. To reproduce:
1. Create a SystemVerilog + Testbench/Design project
2. Paste `rtl/apb_slave.v` into the Design panel
3. Paste `tb/apb_tb_top.sv` into the Testbench panel
4. Select Riviera-PRO as the simulator, enable UVM 1.2
5. Run

## Author
Saurabh Manerikar — [LinkedIn](https://linkedin.com/in/saurabh-manerikar7b1815263)
