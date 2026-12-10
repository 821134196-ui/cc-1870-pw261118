# Waveform spot checks (sim/frame_scan.vcd)

Open `sim/frame_scan.vcd` in any VCD viewer (GTKWave, Surfer, or VS Code
WaveTrace). Signals of interest are on `tb_frame_scan.dut`:

`clk rst h_cnt v_cnt de hsync vsync rgb frame_ver commit eff_row_ver
 eff_cur_ver staged_row_valid staged_cur_valid base_ready cur_ready`

| Case | Time (ns) | What to look for |
|---|---|---|
| Reset / first frame | 0 - 16 720 | `frame_ver=00` the whole frame, `rgb=0000` on DE, cursor parked off-screen |
| Half pair, base only | 16 720 - 33 440 | A row accepted (`base_ready=1` during h=0..15), `cur_ready` high but no cursor beat; `commit` never pulses; frame 1 still `00` |
| Half pair completed | 33 440 - 50 160 | one `commit` pulse at `h=0,v=37`; `frame_ver` becomes `11` right after; no mismatch cursor accepted |
| Same-blanking pair | 50 160 - 66 880 | B row + cursor on its EOP edge; single commit at end of blanking |
| Version interleave | 66 880 - 83 600 | `base_ready=0` for the C row while D is staged, `cur_ready=0` for cursor C while D row staged; D cursor then accepted; commit pairs D/D |
| Active-region refusal | ~83 600+ | `de=1` while `base_ready=cur_ready=0` |
| Row + cursor on last blanking edge | 41 835 000 | E row starts at `h=6,v=37`, EOP + cursor at `h=21,v=37`; `commit` is high in that same cycle and `eff_row_ver==eff_cur_ver==5f` |
| Adjacent edges | 50 195 000 | G row EOP at `h=20`, cursor at `h=21` on the last blanking cycle; commit at `h=21` includes both |
| Insufficient blanking | ~58 300 000 | `base_ready=0` for a 16-pixel row offered at `h=7,v=37` |
| Abandoned row | ~75 100 000 | SOP accepted at `v=4`, traffic stops; no `commit`; `staged_row_valid` stays 0 |
