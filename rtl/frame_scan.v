// ---------------------------------------------------------------------------
// frame_scan.v -- versioned double-buffered scan controller
//
// Storage (hard budget):
//   * two base rows, H_ACTIVE pixels of DW bits each
//   * two cursor configurations (x, y, rgb)
//
// Update contract
//   During vertical blanking the host may present
//     - one full base row (SOP on pixel 0, EOP on pixel H_ACTIVE-1),
//     - one cursor configuration,
//   each tagged with a version.  A (base,cursor) pair is committed only when
//   both halves of the SAME version have been accepted.  If blanking ends with
//   only one half, the previously committed pair keeps scanning; the new half
//   stays staged in the spare slot and may be completed in any later blanking.
//
// Acceptance is constrained, never lossy:
//   * base_ready/cur_ready are 0 outside vertical blanking,
//   * a base row is admitted only when the remaining blanking cycles can hold
//     the whole remainder of the row, so an accepted row can never be cut by
//     the blanking boundary,
//   * once one half of version V is staged, only the other half of V is
//     accepted; mismatching valid beats see ready=0 and must be retried,
//   * beat framing is enforced (SOP/EOP/version) -- a malformed beat is
//     refused with ready=0 rather than partially written.
//
// The scan counters free-run from reset: ready/valid never stalls a pixel.
// Frame period is therefore fixed at H_TOTAL * V_TOTAL clocks.
//
// Reset image: both base rows zero (black), both cursors parked off-screen,
// committed version 0.  The first frame is black with frame_ver == 0.
//
// Parameter note: XW/YW must be wide enough for H/V coordinates (XW >=
// ceil(log2(H_TOTAL)), YW >= ceil(log2(V_TOTAL))); VW must distinguish the
// versions the host uses.
// ---------------------------------------------------------------------------
`timescale 1ns/1ps
module frame_scan #(
    parameter integer H_ACTIVE = 16,
    parameter integer H_FRONT  = 2,
    parameter integer H_SYNC   = 2,
    parameter integer H_BACK   = 2,
    parameter integer V_ACTIVE = 4,
    parameter integer V_FRONT  = 2,
    parameter integer V_SYNC   = 2,
    parameter integer V_BACK   = 30,
    parameter integer DW       = 16,
    parameter integer XW       = 12,
    parameter integer YW       = 12,
    parameter integer VW       = 8,
    parameter integer CUR_W    = 2,
    parameter integer CUR_H    = 2
) (
    input  wire            clk,
    input  wire            rst,
    // video timing / pixels
    output wire            hsync,
    output wire            vsync,
    output wire            de,
    output wire [DW-1:0]   rgb,
    output wire [VW-1:0]   frame_ver,
    // base row update
    input  wire            base_valid,
    input  wire            base_sop,
    input  wire            base_eop,
    input  wire [DW-1:0]   base_pix,
    input  wire [VW-1:0]   base_ver,
    output wire            base_ready,
    // cursor update
    input  wire            cur_valid,
    input  wire [XW-1:0]   cur_x,
    input  wire [YW-1:0]   cur_y,
    input  wire [DW-1:0]   cur_rgb,
    input  wire [VW-1:0]   cur_ver,
    output wire            cur_ready
);

    // ------------------------------------------------------------------
    // Derived timing
    // ------------------------------------------------------------------
    localparam integer H_TOTAL = H_ACTIVE + H_FRONT + H_SYNC + H_BACK;
    localparam integer V_TOTAL = V_ACTIVE + V_FRONT + V_SYNC + V_BACK;
    localparam integer HCW = (H_TOTAL <= 1) ? 1 : $clog2(H_TOTAL);
    localparam integer VCW = (V_TOTAL <= 1) ? 1 : $clog2(V_TOTAL);
    localparam integer PW  = (H_ACTIVE <= 1) ? 1 : $clog2(H_ACTIVE + 1);

    localparam [31:0] H_ACTIVE_U = H_ACTIVE;
    localparam [31:0] H_TOTAL_U  = H_TOTAL;
    localparam [31:0] V_ACTIVE_U = V_ACTIVE;
    localparam [31:0] V_TOTAL_U  = V_TOTAL;

    // ------------------------------------------------------------------
    // Free-running scan counters (never stalled by update traffic)
    // ------------------------------------------------------------------
    reg [HCW-1:0] h_cnt;
    reg [VCW-1:0] v_cnt;

    wire [31:0] h_cnt_u = {{(32-HCW){1'b0}}, h_cnt};
    wire [31:0] v_cnt_u = {{(32-VCW){1'b0}}, v_cnt};

    wire h_active = (h_cnt_u < H_ACTIVE_U);
    wire v_active = (v_cnt_u < V_ACTIVE_U);
    wire in_vblank = !v_active;
    wire de_int = h_active && v_active;

    assign de    = de_int;
    assign hsync = (h_cnt_u >= (H_ACTIVE + H_FRONT)) &&
                   (h_cnt_u <  (H_ACTIVE + H_FRONT + H_SYNC));
    assign vsync = (v_cnt_u >= (V_ACTIVE + V_FRONT)) &&
                   (v_cnt_u <  (V_ACTIVE + V_FRONT + V_SYNC));

    always @(posedge clk) begin
        if (rst) begin
            h_cnt <= {HCW{1'b0}};
            v_cnt <= {VCW{1'b0}};
        end else if (h_cnt_u == (H_TOTAL - 1)) begin
            h_cnt <= {HCW{1'b0}};
            v_cnt <= (v_cnt_u == (V_TOTAL - 1)) ? {VCW{1'b0}} : v_cnt + 1'b1;
        end else begin
            h_cnt <= h_cnt + 1'b1;
        end
    end

    // ------------------------------------------------------------------
    // Pixel storage: exactly two base rows, written on the spare buffer
    // ------------------------------------------------------------------
    reg [DW-1:0] row_mem0 [0:H_ACTIVE-1];
    reg [DW-1:0] row_mem1 [0:H_ACTIVE-1];

    // committed image state
    reg            base_commit_sel;   // row buffer currently scanned
    reg            have_image;
    reg [VW-1:0]   frame_ver_r;
    reg [XW-1:0]   committed_x;
    reg [YW-1:0]   committed_y;
    reg [DW-1:0]   committed_rgb;

    // staged (accepted, not yet committed) half-images
    reg            staged_row_valid;
    reg [VW-1:0]   staged_row_ver;
    reg            row_in_progress;
    reg [PW-1:0]   row_wr_ptr;
    reg [VW-1:0]   row_ver;

    reg            staged_cur_valid;
    reg [VW-1:0]   staged_cur_ver;
    reg [XW-1:0]   staged_cur_x;
    reg [YW-1:0]   staged_cur_y;
    reg [DW-1:0]   staged_cur_rgb;

    wire base_stage_sel = ~base_commit_sel;

    // ------------------------------------------------------------------
    // Base-side acceptance rules (combinational feedback, no state change)
    // ------------------------------------------------------------------
    wire base_sop_ok = row_in_progress ? (base_sop == 1'b0) : (base_sop == 1'b1);
    wire base_eop_exp = (row_wr_ptr == (H_ACTIVE - 1));
    wire base_eop_ok  = (base_eop == base_eop_exp);
    wire base_ver_ok = row_in_progress
                     ? (base_ver == row_ver)
                     : (!staged_cur_valid || (base_ver == staged_cur_ver));
    wire base_slot_ok = !staged_row_valid;

    wire [31:0] base_n_after = row_in_progress
        ? (H_ACTIVE_U - 32'd1 - {{(32-PW){1'b0}}, row_wr_ptr})
        : (H_ACTIVE_U - 32'd1);
    wire [31:0] rows_after = V_TOTAL_U - 32'd1 - v_cnt_u;
    wire [31:0] cycles_after = rows_after * H_TOTAL_U
                             + (H_TOTAL - 1) - h_cnt_u;
    wire base_guard_ok = (base_n_after <= cycles_after);

    assign base_ready = in_vblank && base_slot_ok && base_sop_ok &&
                        base_eop_ok && base_ver_ok && base_guard_ok;

    // ------------------------------------------------------------------
    // Cursor-side acceptance rules
    // ------------------------------------------------------------------
    wire cur_row_ver_ok = !row_in_progress || (cur_ver == row_ver);
    wire cur_ver_ok  = (!staged_row_valid || (cur_ver == staged_row_ver)) &&
                       (!staged_cur_valid || (cur_ver == staged_cur_ver));

    assign cur_ready = in_vblank && cur_row_ver_ok && cur_ver_ok;

    wire base_accept = base_valid && base_ready;
    wire cur_accept  = cur_valid  && cur_ready;

    // ------------------------------------------------------------------
    // Pair commit on the final vertical-blanking cycle.  The decision
    // includes beats accepted on that very cycle, so traffic may run
    // right up to the last blanking edge.
    // ------------------------------------------------------------------
    wire [VW-1:0] eff_row_ver = staged_row_valid ? staged_row_ver
                              : (base_sop ? base_ver : row_ver);
    wire eff_row_ok = staged_row_valid || (base_accept && base_eop);
    wire [VW-1:0] eff_cur_ver = staged_cur_valid ? staged_cur_ver : cur_ver;
    wire eff_cur_ok = staged_cur_valid || cur_accept;

    wire commit = in_vblank && (v_cnt_u == (V_TOTAL - 1)) &&
                  eff_row_ok && eff_cur_ok &&
                  (eff_row_ver == eff_cur_ver);

    // ------------------------------------------------------------------
    // Update sequencer
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            base_commit_sel  <= 1'b0;
            have_image       <= 1'b0;
            frame_ver_r      <= {VW{1'b0}};
            committed_x      <= {XW{1'b1}};   // parked off-screen
            committed_y      <= {YW{1'b1}};
            committed_rgb    <= {DW{1'b0}};
            staged_row_valid <= 1'b0;
            staged_row_ver   <= {VW{1'b0}};
            row_in_progress  <= 1'b0;
            row_wr_ptr       <= {PW{1'b0}};
            row_ver          <= {VW{1'b0}};
            staged_cur_valid <= 1'b0;
            staged_cur_ver   <= {VW{1'b0}};
            staged_cur_x     <= {XW{1'b1}};
            staged_cur_y     <= {YW{1'b1}};
            staged_cur_rgb   <= {DW{1'b0}};
        end else begin
            // A base row that was abandoned mid-stream is discarded when
            // the active region starts; it can never affect the display.
            if (v_active) begin
                row_in_progress <= 1'b0;
                row_wr_ptr      <= {PW{1'b0}};
            end

            if (base_accept) begin
                if (base_commit_sel) begin
                    row_mem0[row_wr_ptr] <= base_pix;
                end else begin
                    row_mem1[row_wr_ptr] <= base_pix;
                end
                if (base_sop) begin
                    row_ver         <= base_ver;
                    row_in_progress <= 1'b1;
                end
                if (base_eop) begin
                    row_in_progress  <= 1'b0;
                    row_wr_ptr       <= {PW{1'b0}};
                    staged_row_valid <= 1'b1;
                    staged_row_ver   <= base_sop ? base_ver : row_ver;
                end else begin
                    row_wr_ptr <= row_wr_ptr + 1'b1;
                end
            end

            if (cur_accept) begin
                staged_cur_valid <= 1'b1;
                staged_cur_ver   <= cur_ver;
                staged_cur_x     <= cur_x;
                staged_cur_y     <= cur_y;
                staged_cur_rgb   <= cur_rgb;
            end

            if (commit) begin
                base_commit_sel  <= base_stage_sel;
                have_image       <= 1'b1;
                frame_ver_r      <= eff_row_ver;
                committed_x      <= cur_accept ? cur_x : staged_cur_x;
                committed_y      <= cur_accept ? cur_y : staged_cur_y;
                committed_rgb    <= cur_accept ? cur_rgb : staged_cur_rgb;
                staged_row_valid <= 1'b0;
                staged_cur_valid <= 1'b0;
                row_in_progress  <= 1'b0;
                row_wr_ptr       <= {PW{1'b0}};
            end
        end
    end

    // ------------------------------------------------------------------
    // Scan-out path
    // ------------------------------------------------------------------
    // Keep the row address in range during blanking (result is masked by
    // DE anyway); this also keeps the inferred RAM read ports legal.
    wire [HCW-1:0] h_row_addr = h_active ? h_cnt : {HCW{1'b0}};
    wire [DW-1:0] base_pixel = base_commit_sel ? row_mem1[h_row_addr]
                                               : row_mem0[h_row_addr];

    wire [31:0] cur_x_u   = {{(32-XW){1'b0}}, committed_x};
    wire [31:0] cur_y_u   = {{(32-YW){1'b0}}, committed_y};
    wire cur_hit_x = (h_cnt_u >= cur_x_u) && (h_cnt_u < (cur_x_u + CUR_W));
    wire cur_hit_y = (v_cnt_u >= cur_y_u) && (v_cnt_u < (cur_y_u + CUR_H));
    wire cur_hit   = have_image && cur_hit_x && cur_hit_y;

    wire [DW-1:0] scan_pixel = cur_hit ? committed_rgb
                                       : (have_image ? base_pixel : {DW{1'b0}});

    assign rgb       = de_int ? scan_pixel : {DW{1'b0}};
    assign frame_ver = frame_ver_r;

endmodule
