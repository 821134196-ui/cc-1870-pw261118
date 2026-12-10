# Versioned frame scan + cursor update (Verilog)

Scan-out module for a base image row and a cursor overlay, with a
versioned update interface. The pixel path may be far faster or slower
than the update path: the display always shows one *complete* committed
version, never a mix of an old base and a new cursor.

## Deliverables

```
rtl/frame_scan.v          synthesizable RTL (one module, no latches)
tb/tb_frame_scan.v        self-checking testbench (no image files)
run_sim.bat               Windows: compile + run the simulation
run_synth.bat             Windows: Yosys synth + latch assertion
Makefile                  same two flows for WSL/Linux/macOS
doc/waveform_checks.md    what to inspect in sim/frame_scan.vcd
.gitattributes            keep .bat CRLF and Verilog files LF
```

## Interface

| Signal | Dir | Width | Meaning |
|---|---|---|---|
| `clk`, `rst` | in | 1 | clock; synchronous active-high reset |
| `hsync`, `vsync` | out | 1 | timing, active high, derived from counters |
| `de` | out | 1 | active-video qualifier |
| `rgb` | out | `DW` | pixel: base row or cursor color, 0 outside DE |
| `frame_ver` | out | `VW` | version of the pair being scanned |
| `base_valid/sop/eop/pix/ver` | in | - | base row stream; SOP on pixel 0, EOP on pixel `H_ACTIVE-1` |
| `base_ready` | out | 1 | acceptance for the current beat |
| `cur_valid/x/y/rgb/ver` | in | - | one cursor configuration per update |
| `cur_ready` | out | 1 | acceptance for the cursor configuration |

Default parameters: `H_ACTIVE=16`, `H_FRONT=H_SYNC=H_BACK=2`,
`V_ACTIVE=4`, `V_FRONT=2`, `V_SYNC=2`, `V_BACK=30`, `DW=16`, `VW=8`,
cursor `2x2`. So `H_TOTAL=22`, `V_TOTAL=38`, frame period `836` clocks.

## Update contract

* A `(base, cursor)` pair is committed **only** when both halves carry the
  **same version**. The commit is atomic at the end of vertical blanking
  (the last blanking clock edge), so the next frame scans the new pair and
  the previous frame is untouched. No mid-frame change is possible.
* If blanking ends with only one half accepted, the old committed pair keeps
  scanning. The accepted half stays staged in the spare row buffer / spare
  cursor slot and is completed in any **later** blanking. The host may take
  arbitrarily long to deliver the other half.
* Acceptance is constrained, never lossy:
  * `base_ready`/`cur_ready` are 0 outside vertical blanking.
  * A base row is admitted only if the remaining blanking clocks can hold
    the entire remainder of the row. An accepted row is never truncated by
    the blanking boundary.
  * Once one half of version `V` is staged, only the other half of `V` is
    accepted; mismatch beats see `ready=0` and must be retried.
  * Beat framing is enforced (`SOP` on pixel 0, `EOP` on the last pixel,
    constant version inside a row). Malformed beats are refused, never
    partially written.
  * A row abandoned mid-stream is discarded when active video starts and
    never occupied the scan-out buffer.
* Storage is exactly **two base rows** and **two cursor configurations**.
  The committed pair is scanned; the other row/config is the staging slot.
* The scan counters free-run from reset. They never stall for updates, so
  the refresh period is always `H_TOTAL*V_TOTAL` clocks.
* Reset image: base rows zero (black), cursors parked off-screen,
  `frame_ver=0`. Frame 0 is deterministically black.

## Simulation and synthesis (Windows, cmd.exe)

```bat
run_sim.bat      :: iverilog + vvp; prints PASS/FAIL
run_synth.bat    :: yosys; fails on inferred latches
```

The VCD is written to `sim\frame_scan.vcd`.

WSL/Linux/macOS equivalents:

```sh
make sim
make synth
```

## Testbench coverage

The testbench generates base stripes per version (`0xA000|x`, `0xB000|x`,
...) and cursor rectangles at distinct coordinates, checked pixel-by-pixel
against a model. It self-checks, among others:

* every active pixel's color and the `frame_ver` constant within a frame;
* exactly `V_ACTIVE` lines of `H_ACTIVE` pixels per frame;
* the frame-start period is always `H_TOTAL*V_TOTAL`;
* base-only blanking changes nothing; the pair commits one blanking later;
* both halves in one blanking, cursor on the row's EOP edge;
* version interleave: mismatching halves refused, matching half completes;
* updates refused during active video;
* full-length row plus cursor on the **final blanking edge** (committed on
  that same clock edge);
* full-length row and cursor on **adjacent edges**, both on the last
  blanking line, commit includes the final edge;
* a row that cannot fit in the remaining blanking is refused with
  `ready=0`;
* an abandoned partial row leaves no trace and does not block the next one;
* reset yields the black version-0 frame.

Observed commits in the passing run: A, B, D, E, G, F, C — seven atomic
pairs, no extra commits from half-delivered versions.

## Verification status / limits

Verified on this machine with **Icarus Verilog 11.0** (simulation) and
**Yosys 0.23** (synthesis, latch assertion, `check -assert`).

Not verified here (tools absent, nothing installed):

* Verilator lint (`verilator` not present);
* vendor synthesis / timing closure (`vivado`, `quartus`, `yosys-vhd` flow);
* GTKWave GUI inspection (only the VCD is produced; see
  `doc/waveform_checks.md` for the time points to inspect);
* Windows `.bat` execution was not run on Windows. The commands are plain
  `iverilog`/`vvp`/`yosys` invocations with `%~dp0`-relative paths; the
  equivalent POSIX commands were executed and pass.

Parameter note: `XW`/`YW` must cover `H_TOTAL`/`V_TOTAL`, and `VW` must
distinguish the versions in use. A small parameter sweep (`H_ACTIVE` 8/16/32, `V_ACTIVE` 3/4/8, plus
zero front/back porch variants with `H_SYNC=V_SYNC=1`) was synthesized
without latches.
