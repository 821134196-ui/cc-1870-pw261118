// ---------------------------------------------------------------------------
// tb_frame_scan.v -- self-checking testbench for frame_scan
//
// No image files are loaded.  Pixel stripes are generated from the version
// tag (base = 0xA000|0xB000|... + x) and cursors are placed at distinct
// coordinates per version.
//
// Checks:
//   * every active pixel (DE high) equals the stripe/cursor model for the
//     version that must be visible in that frame
//   * frame_ver is constant for the whole frame and matches the last
//     atomically committed (base,cursor) pair
//   * exactly V_ACTIVE lines of H_ACTIVE pixels per frame
//   * vsync/frame-start period is always exactly H_TOTAL*V_TOTAL clocks
//   * base-only blanking leaves the displayed frame unchanged
//   * version-interleaved traffic is refused with ready=0 and can be
//     completed in the next blanking
//   * max-length row plus cursor pressed onto the final blanking edge is
//     committed on that very edge
//   * a full row that cannot fit in the remaining blanking is refused
//   * updates during the active region are refused
//   * reset yields a deterministic black first frame with version 0
//
// Pass/fail is printed; sim/frame_scan.vcd holds the waveform for the
// blanking-edge, version-interleave and reset cases.
// ---------------------------------------------------------------------------
`timescale 1ns/1ps

module tb_frame_scan;

    localparam integer H_ACTIVE = 16;
    localparam integer H_FRONT  = 2;
    localparam integer H_SYNC   = 2;
    localparam integer H_BACK   = 2;
    localparam integer V_ACTIVE = 4;
    localparam integer V_FRONT  = 2;
    localparam integer V_SYNC   = 2;
    localparam integer V_BACK   = 30;
    localparam integer DW       = 16;
    localparam integer XW       = 12;
    localparam integer YW       = 12;
    localparam integer VW       = 8;
    localparam integer CUR_W    = 2;
    localparam integer CUR_H    = 2;

    localparam integer H_TOTAL = H_ACTIVE + H_FRONT + H_SYNC + H_BACK; // 22
    localparam integer V_TOTAL = V_ACTIVE + V_FRONT + V_SYNC + V_BACK; // 38
    localparam integer FRAME_CLKS = H_TOTAL * V_TOTAL;                 // 836

    // Version map
    localparam [VW-1:0] V_A = 8'h11;
    localparam [VW-1:0] V_B = 8'h22;
    localparam [VW-1:0] V_C = 8'h33;
    localparam [VW-1:0] V_D = 8'h44;   // version-interleave group
    localparam [VW-1:0] V_E = 8'h5F;   // last-blanking-edge group
    localparam [VW-1:0] V_F = 8'h77;   // cursor-first group
    localparam [VW-1:0] V_G = 8'h66;   // adjacent-edge group

    // ------------------------------------------------------------------
    // DUT
    // ------------------------------------------------------------------
    reg  clk = 1'b0;
    reg  rst = 1'b1;
    always #5 clk = ~clk;

    wire            hsync, vsync, de;
    wire [DW-1:0]   rgb;
    wire [VW-1:0]   frame_ver;

    reg             base_valid = 1'b0;
    reg             base_sop   = 1'b0;
    reg             base_eop   = 1'b0;
    reg  [DW-1:0]   base_pix   = {DW{1'b0}};
    reg  [VW-1:0]   base_ver   = {VW{1'b0}};
    wire            base_ready;

    reg             cur_valid = 1'b0;
    reg  [XW-1:0]   cur_x     = {XW{1'b0}};
    reg  [YW-1:0]   cur_y     = {YW{1'b0}};
    reg  [DW-1:0]   cur_rgb   = {DW{1'b0}};
    reg  [VW-1:0]   cur_ver   = {VW{1'b0}};
    wire            cur_ready;

    frame_scan #(
        .H_ACTIVE(H_ACTIVE), .H_FRONT(H_FRONT), .H_SYNC(H_SYNC),
        .H_BACK(H_BACK), .V_ACTIVE(V_ACTIVE), .V_FRONT(V_FRONT),
        .V_SYNC(V_SYNC), .V_BACK(V_BACK), .DW(DW), .XW(XW), .YW(YW),
        .VW(VW), .CUR_W(CUR_W), .CUR_H(CUR_H)
    ) dut (
        .clk(clk), .rst(rst),
        .hsync(hsync), .vsync(vsync), .de(de), .rgb(rgb),
        .frame_ver(frame_ver),
        .base_valid(base_valid), .base_sop(base_sop), .base_eop(base_eop),
        .base_pix(base_pix), .base_ver(base_ver), .base_ready(base_ready),
        .cur_valid(cur_valid), .cur_x(cur_x), .cur_y(cur_y),
        .cur_rgb(cur_rgb), .cur_ver(cur_ver), .cur_ready(cur_ready)
    );

    // ------------------------------------------------------------------
    // Model
    // ------------------------------------------------------------------
    function [DW-1:0] exp_base;
        input [VW-1:0] ver;
        input integer  x;
        begin
            case (ver)
                V_A:     exp_base = {4'hA, 12'h000} | x;
                V_B:     exp_base = {4'hB, 12'h000} | x;
                V_C:     exp_base = {4'hC, 12'h000} | x;
                V_D:     exp_base = {4'hF, 12'h000} | x;
                V_E:     exp_base = {4'hE, 12'h000} | x;
                V_F:     exp_base = {4'hD, 12'h000} | x;
                V_G:     exp_base = {4'h6, 12'h000} | x;
                default: exp_base = {DW{1'b0}};
            endcase
        end
    endfunction

    task exp_cursor;
        input  [VW-1:0] ver;
        output integer  cx;
        output integer  cy;
        output [DW-1:0] crgb;
        begin
            cx = 99; cy = 99; crgb = {DW{1'b0}};
            case (ver)
                V_A: begin cx = 2;  cy = 1; crgb = 16'hFF01; end
                V_B: begin cx = 8;  cy = 2; crgb = 16'hFF02; end
                V_C: begin cx = 0;  cy = 0; crgb = 16'hFF03; end
                V_D: begin cx = 15; cy = 3; crgb = 16'hFF44; end
                V_E: begin cx = 5;  cy = 1; crgb = 16'hFF5F; end
                V_F: begin cx = 6;  cy = 2; crgb = 16'hFF77; end
                V_G: begin cx = 3;  cy = 2; crgb = 16'hFF66; end
                default: ;
            endcase
        end
    endtask

    function [DW-1:0] exp_pixel;
        input [VW-1:0] ver;
        input integer  x;
        input integer  y;
        integer        cx, cy;
        reg [DW-1:0]   crgb;
        begin
            // cursor geometry, mirrored from exp_cursor (functions cannot
            // call tasks in Verilog-2005)
            cx = 99; cy = 99; crgb = {DW{1'b0}};
            case (ver)
                V_A: begin cx = 2;  cy = 1; crgb = 16'hFF01; end
                V_B: begin cx = 8;  cy = 2; crgb = 16'hFF02; end
                V_C: begin cx = 0;  cy = 0; crgb = 16'hFF03; end
                V_D: begin cx = 15; cy = 3; crgb = 16'hFF44; end
                V_E: begin cx = 5;  cy = 1; crgb = 16'hFF5F; end
                V_F: begin cx = 6;  cy = 2; crgb = 16'hFF77; end
                V_G: begin cx = 3;  cy = 2; crgb = 16'hFF66; end
                default: ;
            endcase
            if ((cx != 99) && (x >= cx) && (x < cx + CUR_W) &&
                (y >= cy) && (y < cy + CUR_H))
                exp_pixel = crgb;
            else
                exp_pixel = exp_base(ver, x);
        end
    endfunction

    // ------------------------------------------------------------------
    // Scoreboard
    // ------------------------------------------------------------------
    integer errors = 0;
    integer cyc    = 0;

    reg [VW-1:0] visible_model = {VW{1'b0}}; // set by stimulus after a commit
    reg [VW-1:0] exp_ver       = {VW{1'b0}};
    reg          frame_active  = 1'b0;
    integer      px_frame      = 0;
    integer      lines_frame   = 0;
    integer      line_len      = 0;
    reg          de_prev       = 1'b0;
    integer      last_start_cyc = 0;
    reg          have_last     = 1'b0;
    integer      period_checks = 0;
    integer      frames_done   = 0;

    task fail;
        input [8*96-1:0] msg;
        begin
            errors = errors + 1;
            $display("[%0t] FAIL: %0s  (h=%0d v=%0d frame_ver=%02h exp=%02h)",
                     $time, msg, dut.h_cnt, dut.v_cnt, frame_ver, exp_ver);
        end
    endtask

    // Cycle-accurate pixel monitor.  Everything is sampled at the falling
    // edge, mid-cycle, where counters and the combinational video outputs
    // are stable (no read/write race with the DUT's posedge logic).
    always @(negedge clk) begin
        cyc = cyc + 1;
        if (rst) begin
            frame_active <= 1'b0;
            de_prev      <= 1'b0;
            have_last    <= 1'b0;
            px_frame      = 0;
            lines_frame   = 0;
            line_len      = 0;
        end else begin
            // ---- frame start (counter state, not sync pulse) --------
            if (dut.h_cnt == 0 && dut.v_cnt == 0) begin
                if (frame_active) begin
                    if (px_frame != H_ACTIVE * V_ACTIVE)
                        fail("previous frame had wrong active pixel count");
                    if (lines_frame != V_ACTIVE)
                        fail("previous frame had wrong active line count");
                end
                if (have_last && ((cyc - last_start_cyc) != FRAME_CLKS))
                    fail("frame period is not H_TOTAL*V_TOTAL");
                if (have_last) period_checks = period_checks + 1;
                last_start_cyc = cyc;
                have_last      = 1'b1;
                frame_active   = 1'b1;
                px_frame       = 0;
                lines_frame    = 0;
                line_len       = 0;
                exp_ver        = visible_model;
            end

            if (de) begin
                if (frame_ver !== exp_ver)
                    fail("frame_ver changed inside a frame");
                if (rgb !== exp_pixel(exp_ver, dut.h_cnt, dut.v_cnt)) begin
                    $display("  pixel x=%0d y=%0d got %04h exp %04h ver %02h",
                             dut.h_cnt, dut.v_cnt, rgb,
                             exp_pixel(exp_ver, dut.h_cnt, dut.v_cnt), exp_ver);
                    fail("pixel color does not match version model");
                end
                if (!de_prev) begin
                    lines_frame = lines_frame + 1;
                    line_len    = 0;
                end
                line_len = line_len + 1;
                px_frame = px_frame + 1;
            end else if (de_prev && frame_active) begin
                if (line_len != H_ACTIVE)
                    fail("active line length is not H_ACTIVE");
                line_len = 0;
            end

            if (dut.h_cnt == H_TOTAL-1 && dut.v_cnt == V_TOTAL-1)
                frames_done = frames_done + 1;

            de_prev <= de;
        end
    end

    // ------------------------------------------------------------------
    // Commit monitor: every commit must pair equal versions; the E-group
    // commit must happen on the final blanking cycle.
    // ------------------------------------------------------------------
    integer      commit_count = 0;
    reg [VW-1:0] last_commit_ver = {VW{1'b0}};

    // Commit is sampled at the rising edge, where the decision is captured;
    // the decision depends on TB-driven inputs, so a falling-edge sample
    // would race with the stimulus task driving those inputs.
    always @(posedge clk) begin
        if (!rst && dut.commit) begin
            commit_count = commit_count + 1;
            last_commit_ver = dut.eff_row_ver;
            $display("[%0t] commit #%0d ver=%02h at h=%0d v=%0d",
                     $time, commit_count, dut.eff_row_ver,
                     dut.h_cnt, dut.v_cnt);
            if (dut.eff_row_ver !== dut.eff_cur_ver)
                fail("commit paired two different versions");
            if ((dut.eff_row_ver == V_E || dut.eff_row_ver == V_G) &&
                !(dut.h_cnt == H_TOTAL-1 && dut.v_cnt == V_TOTAL-1))
                fail("last-edge group did not commit on the final blanking edge");
        end
    end

    // ------------------------------------------------------------------
    // Drive helpers
    //
    // A "cycle" is driven from the falling edge (inputs applied, ready
    // sampled 1 ns later, both inside the same cycle); the beat is accepted
    // on the following rising edge.  Synchronisation also happens on falling
    // edges, so counter reads are unambiguous.
    // ------------------------------------------------------------------
    integer br, cr; // sampled ready levels

    task drive_now;
        input             bv;
        input             b_sop;
        input             b_eop;
        input [DW-1:0]    b_pix;
        input [VW-1:0]    b_ver;
        input             cv;
        input [XW-1:0]    c_x;
        input [YW-1:0]    c_y;
        input [DW-1:0]    c_rgb;
        input [VW-1:0]    c_ver;
        begin
            base_valid = bv;  base_sop = b_sop; base_eop = b_eop;
            base_pix   = b_pix; base_ver = b_ver;
            cur_valid  = cv;  cur_x = c_x; cur_y = c_y;
            cur_rgb    = c_rgb; cur_ver = c_ver;
            // ready belongs to the cycle that captures this beat
            #1;
            br = base_ready;
            cr = cur_ready;
        end
    endtask

    task drive_cycle;
        input             bv;
        input             b_sop;
        input             b_eop;
        input [DW-1:0]    b_pix;
        input [VW-1:0]    b_ver;
        input             cv;
        input [XW-1:0]    c_x;
        input [YW-1:0]    c_y;
        input [DW-1:0]    c_rgb;
        input [VW-1:0]    c_ver;
        begin
            @(negedge clk);
            drive_now(bv, b_sop, b_eop, b_pix, b_ver,
                      cv, c_x, c_y, c_rgb, c_ver);
        end
    endtask

    task idle_cycle;
        begin
            drive_cycle(0, 0, 0, {DW{1'b0}}, {VW{1'b0}},
                        0, {XW{1'b0}}, {YW{1'b0}}, {DW{1'b0}}, {VW{1'b0}});
        end
    endtask

    // Position inside the cycle whose counters are (th,tv), on its falling
    // edge.  The caller must then use drive_now() for the first beat: it
    // applies the inputs in this same cycle and the beat is captured on the
    // following rising edge.  Subsequent beats use drive_cycle() as usual.
    task wait_cycle;
        input integer th;
        input integer tv;
        begin
            @(negedge clk);
            while (!(dut.h_cnt == th && dut.v_cnt == tv))
                @(negedge clk);
        end
    endtask

    task wait_vblank_start;
        begin
            wait_cycle(0, V_ACTIVE);
        end
    endtask

    // Send a full-length row.  When with_cur=1 the cursor beat rides on the
    // same cycle as the last (EOP) pixel of the row.
    task send_row;
        input [VW-1:0] ver;
        input          with_cur;
        input [XW-1:0] c_x;
        input [YW-1:0] c_y;
        input [DW-1:0] c_rgb;
        integer i;
        begin
            for (i = 0; i < H_ACTIVE; i = i + 1) begin
                if (i == 0)
                    drive_now(1'b1, 1'b1, 1'b0,
                              exp_base(ver, 0), ver,
                              (with_cur && (H_ACTIVE == 1)),
                              c_x, c_y, c_rgb, ver);
                else
                    drive_cycle(1'b1, 1'b0, (i == H_ACTIVE-1),
                                exp_base(ver, i), ver,
                                (with_cur && (i == H_ACTIVE-1)),
                                c_x, c_y, c_rgb, ver);
                if (!br)
                    fail("base beat refused during a scheduled row");
                if (with_cur && (i == H_ACTIVE-1) && !cr)
                    fail("cursor beat refused on EOP cycle");
            end
            idle_cycle;
        end
    endtask

    task send_cursor;
        input [VW-1:0] ver;
        input [XW-1:0] c_x;
        input [YW-1:0] c_y;
        input [DW-1:0] c_rgb;
        begin
            drive_now(1'b0, 0, 0, {DW{1'b0}}, ver,
                      1'b1, c_x, c_y, c_rgb, ver);
            if (!cr) fail("cursor beat refused");
            idle_cycle;
        end
    endtask

    // ------------------------------------------------------------------
    // Stimulus
    // ------------------------------------------------------------------
    integer cx, cy;
    integer i;
    reg [DW-1:0] crgb;

    initial begin
        $dumpfile("sim/frame_scan.vcd");
        $dumpvars(0, tb_frame_scan);

        // reset: synchronous, held for a few clocks
        rst = 1'b1;
        repeat (4) @(posedge clk);
        #1 rst = 1'b0;   // (0,0) cycle below is frame 0's first pixel

        // ---------------- frame 0 blanking -----------------------------
        // Only the base half arrives: nothing may commit, the black reset
        // image keeps scanning (visible_model stays 0).
        wait_vblank_start;
        send_row(V_A, 1'b0, 0, 0, 0);
        idle_cycle;

        // ---------------- frame 1 blanking -----------------------------
        // Same-version cursor completes the pair; it commits on the last
        // blanking edge, so frame 2 shows A.
        exp_cursor(V_A, cx, cy, crgb);
        wait_vblank_start;
        if (dut.h_cnt !== 0 || dut.v_cnt !== V_ACTIVE)
            fail("cursor sequence not aligned to blanking start");
        send_cursor(V_A, cx[11:0], cy[11:0], crgb);
        visible_model = V_A;

        // ---------------- frame 2 blanking -----------------------------
        // Both halves of B in one blanking, cursor on the row's EOP cycle.
        exp_cursor(V_B, cx, cy, crgb);
        wait_vblank_start;
        send_row(V_B, 1'b1, cx[11:0], cy[11:0], crgb);
        visible_model = V_B;
        // row slot is occupied until commit: a second row must be refused
        drive_cycle(1'b1, 1'b1, 1'b0, exp_base(V_C,0), V_C,
                    1'b0, 0, 0, 0, 0);
        if (br) fail("second base row accepted while slot occupied");
        idle_cycle;

        // ---------------- frame 3 blanking -----------------------------
        // Version interleave: base D staged; cursor C refused at the
        // entrance; base C refused; cursor D completes the pair.
        wait_vblank_start;
        send_row(V_D, 1'b0, 0, 0, 0);
        exp_cursor(V_C, cx, cy, crgb);
        drive_cycle(1'b0, 0, 0, {DW{1'b0}}, {VW{1'b0}},
                    1'b1, cx[11:0], cy[11:0], crgb, V_C);
        if (cr) fail("cursor with wrong version accepted");
        idle_cycle;
        drive_cycle(1'b1, 1'b1, 1'b0, exp_base(V_C,0), V_C,
                    1'b0, 0, 0, 0, 0);
        if (br) fail("base with wrong version accepted");
        idle_cycle;
        exp_cursor(V_D, cx, cy, crgb);
        send_cursor(V_D, cx[11:0], cy[11:0], crgb);
        visible_model = V_D;

        // ---------------- frame 4 active region ------------------------
        // Updates are refused while DE is asserted; frame stays D.
        @(negedge clk);
        while (!de) @(negedge clk);
        drive_now(1'b1, 1'b1, 1'b1, exp_base(V_C,0), V_C,
                  1'b1, 0, 0, 0, V_C);
        if (br || cr) fail("update accepted during active video");
        idle_cycle;

        // ---------------- frame 4 blanking -----------------------------
        // Nothing complete: pair D keeps scanning (frame 5).
        wait_vblank_start;
        idle_cycle;
        visible_model = V_D;

        // ---------------- frame 5 blanking -----------------------------
        // Full-length row + cursor pressed onto the final blanking edge:
        // the row occupies h=6..21 of the last blanking line, and the
        // cursor beat rides on the EOP cycle at (h=21,v=V_TOTAL-1), so the
        // commit decision must include traffic from that very cycle.
        wait_cycle(H_TOTAL - H_ACTIVE, V_TOTAL-1);
        exp_cursor(V_E, cx, cy, crgb);
        for (i = 0; i < H_ACTIVE; i = i + 1) begin
            if (i == 0)
                drive_now(1'b1, 1'b1, 1'b0, exp_base(V_E, 0), V_E,
                          (H_ACTIVE == 1), cx[11:0], cy[11:0], crgb, V_E);
            else
                drive_cycle(1'b1, 1'b0, (i == H_ACTIVE-1),
                            exp_base(V_E, i), V_E,
                            (i == H_ACTIVE-1),
                            cx[11:0], cy[11:0], crgb, V_E);
            if (!br) fail("last-edge row beat refused");
            if ((i == H_ACTIVE-1) && !cr)
                fail("cursor on final blanking edge refused");
        end
        visible_model = V_E;
        idle_cycle;

        // ---------------- frame 6 blanking -----------------------------
        // Adjacent-edge acceptance: the full row's EOP lands at h=20 and the
        // cursor on the very next edge h=21, the last blanking cycle.  The
        // commit on that final edge must account for both.
        wait_cycle(H_TOTAL - H_ACTIVE - 1, V_TOTAL-1);
        exp_cursor(V_G, cx, cy, crgb);
        for (i = 0; i < H_ACTIVE; i = i + 1) begin
            if (i == 0)
                drive_now(1'b1, 1'b1, 1'b0, exp_base(V_G, 0), V_G,
                          1'b0, cx[11:0], cy[11:0], crgb, V_G);
            else
                drive_cycle(1'b1, 1'b0, (i == H_ACTIVE-1),
                            exp_base(V_G, i), V_G,
                            1'b0, cx[11:0], cy[11:0], crgb, V_G);
            if (!br) fail("adjacent-edge row beat refused");
        end
        // cursor arrives on the next, final blanking edge
        drive_cycle(1'b0, 1'b0, 1'b0, exp_base(V_G, 0), V_G,
                    1'b1, cx[11:0], cy[11:0], crgb, V_G);
        if (dut.h_cnt !== H_TOTAL-1 || dut.v_cnt !== V_TOTAL-1)
            fail("cursor not on the final blanking edge");
        if (!cr) fail("cursor on final edge refused");
        visible_model = V_G;
        idle_cycle;

        // ---------------- frame 7 blanking -----------------------------
        // Cursor-first: only the cursor half of F arrives; nothing commits.
        exp_cursor(V_F, cx, cy, crgb);
        wait_vblank_start;
        send_cursor(V_F, cx[11:0], cy[11:0], crgb);
        visible_model = V_G;   // G committed; F is still half-staged

        // ---------------- frame 8 blanking -----------------------------
        // Base F completes the pair; frame 9 shows F.
        wait_vblank_start;
        send_row(V_F, 1'b0, 0, 0, 0);
        visible_model = V_F;

        // ---------------- frame 9 blanking -----------------------------
        // A full row starting at h=5 of the last blanking line cannot fit
        // in the remaining blanking: it must be refused with ready=0, not
        // truncated by the boundary.
        // first beat at h=7 on the last blanking line: 16 pixels would need
        // columns 7..22, past the blanking end at column 21.
        wait_cycle(7, V_TOTAL-1);
        if (dut.h_cnt !== 7 || dut.v_cnt !== V_TOTAL-1)
            fail("guard test not positioned");
        drive_now(1'b1, 1'b1, 1'b0, exp_base(V_A,0), V_A,
                  1'b0, 0, 0, 0, 0);
        if (br) fail("row accepted with insufficient blanking left");
        idle_cycle;

        // ---------------- frame 10 blanking ----------------------------
        // Abandoned row: SOP accepted, then the host stops mid-row.  The
        // partial row must never be staged; blanking ends with no commit
        // and the display keeps F.
        wait_vblank_start;
        drive_now(1'b1, 1'b1, 1'b0, exp_base(V_C, 0), V_C,
                  1'b0, 0, 0, 0, 0);
        if (!br) fail("SOP of abandoned row refused");
        drive_cycle(1'b1, 1'b0, 1'b0, exp_base(V_C, 1), V_C,
                    1'b0, 0, 0, 0, 0);
        drive_cycle(1'b1, 1'b0, 1'b0, exp_base(V_C, 2), V_C,
                    1'b0, 0, 0, 0, 0);
        idle_cycle;
        visible_model = V_F;

        // ---------------- frame 11 blanking ----------------------------
        // The partial row is gone; a fresh C row commits with cursor C.
        wait_vblank_start;
        if (dut.staged_row_valid)
            fail("abandoned row left in the staging slot");
        exp_cursor(V_C, cx, cy, crgb);
        send_row(V_C, 1'b1, cx[11:0], cy[11:0], crgb);
        visible_model = V_C;

        // ---------------- frame 12 blanking ----------------------------
        wait_vblank_start; idle_cycle;
        visible_model = V_C;

        repeat (FRAME_CLKS + 20) @(posedge clk);

        // ------------------------------------------------------------------
        // exactly A,B,D,E,G,F,C commit; the half-staged pairs and the
        // abandoned row must not produce extra commits.
        if (commit_count != 7)
            fail("unexpected number of commits");

        $display("");
        // $finish does not flush the dump under all simulators
        $dumpflush;
        if (errors == 0) begin
            $display("PASS: %0d frames checked, %0d period checks, 0 errors",
                     frames_done, period_checks);
        end else begin
            $display("FAIL: %0d errors", errors);
        end
        $finish;
    end

    // Global watchdog.  Scaled to the longest stimulus path (counters wait
    // for specific blanking edges) with margin; the whole run is ~840 us.
    initial begin
        #(4000 * FRAME_CLKS);
        $display("FAIL: watchdog timeout");
        $finish;
    end

endmodule
