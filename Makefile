# Convenience targets for POSIX shells (WSL/Linux).  Windows users can use
# run_sim.bat / run_synth.bat instead.
IVERILOG ?= iverilog
VVP      ?= vvp
YOSYS    ?= yosys

SIM_OUT  := sim/tb_frame_scan.vvp

.PHONY: all sim synth clean

all: sim synth

sim: $(SIM_OUT)
	@mkdir -p sim
	$(VVP) $(SIM_OUT)

$(SIM_OUT): rtl/frame_scan.v tb/tb_frame_scan.v
	mkdir -p sim
	$(IVERILOG) -g2012 -o $@ $^

synth:
	$(YOSYS) -p "read_verilog rtl/frame_scan.v; hierarchy -top frame_scan; proc; opt; check -assert; select -assert-none t:$$_DLATCH_* t:$$dlatch %d; synth -top frame_scan; stat"

clean:
	rm -rf sim
