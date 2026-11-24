// tb_three_sipp_em.sv — smoke testbench for the 3-SIPP-EM AI/ML SoC (RV32IM + three_sipp_em_mac).
//   vvp sim/tb_three_sipp_em +IMEM=programs/build/three_sipp_em_smoke.hex
// tohost == 1 -> PASS, else FAIL.
`timescale 1ns/1ps
module tb_three_sipp_em;
  logic clk = 1'b0; always #5 clk = ~clk;
  logic rst;
  logic [31:0] tohost; logic tohost_we;
  logic rv; logic [31:0] rpc, rins, rval; logic rwe; logic [4:0] rrd;

  three_sipp_em_soc dut(
    .clk(clk), .rst(rst), .tohost(tohost), .tohost_we(tohost_we),
    .retire_valid(rv), .retire_pc(rpc), .retire_instr(rins),
    .retire_rd_we(rwe), .retire_rd(rrd), .retire_rd_val(rval)
  );

  string imem_file, dmem_file; integer i;
  longint maxcyc = 64'd1000000000;
  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin $display("FATAL: no +IMEM"); $finish; end
    if ($value$plusargs("MAXCYC=%d", maxcyc)) ;
    for (i = 0; i < 8192; i = i + 1) begin dut.imem[i] = 32'h0000_0013; dut.dram[i] = 32'h0; end
    $display("[TB] Loading IMEM from: %s", imem_file);
    $readmemh(imem_file, dut.imem);
    if ($value$plusargs("DMEM=%s", dmem_file)) begin
      $display("[TB] Loading DRAM from: %s", dmem_file);
      $readmemh(dmem_file, dut.dram);
    end
    rst = 1'b1; repeat (4) @(posedge clk); rst = 1'b0;
    $display("[TB] Reset released");
  end

  // Console UART output trap: writes to 0x1000_0000 are printed to stdout
  always @(posedge clk) begin
    if (!rst && dut.dmem_we && dut.dmem_addr == 32'h1000_0000) begin
      $write("%c", dut.dmem_wdata[7:0]);
      $fflush();
    end
  end

  integer cycle = 0;
  longint n_ret = 0;
  always @(posedge clk) begin
    if (!rst && rv) n_ret <= n_ret + 1;
  end

  always @(posedge clk) begin
    if (!rst) cycle <= cycle + 1;
    if (tohost_we) begin
      $display("[TB] tohost = 0x%08x at cycle %0d", tohost, cycle);
      $display("[TB] retired instructions: %0d", n_ret);
      if (n_ret > 0) $display("[TB] CPI: %0.5f", real'(cycle) / real'(n_ret));
      if (tohost == 32'd1) $display("[TB] PASS"); else $display("[TB] FAIL (code %0d)", tohost);
      $finish;
    end
    if (cycle > maxcyc) begin $display("[TB] TIMEOUT"); $finish; end
  end
endmodule
