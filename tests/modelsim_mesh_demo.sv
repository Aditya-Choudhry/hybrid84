// Expose key handshake and writeback signals from the existing checked GEMM.
`timescale 1ns/1ps
module modelsim_mesh_demo;
  mx_mesh_tb #(.N(16),.X(2),.Y(2)) bench();
  wire [3:0] tile_accept, tile_store, weight_load;
  for(genvar y=0; y<2; y++) for(genvar x=0; x<2; x++) begin
    assign tile_accept[y*2+x]=bench.dut.tile_row[y].east_valid[x];
    assign tile_store[y*2+x]=bench.dut.tile_row[y].tile[x].valid_result[0];
    assign weight_load[y*2+x]=bench.dut.tile_row[y].tile[x].w_valid;
  end
  wire signed [31:0] result_lane0=bench.host_result[31:0];
  bit first_result_seen;
  integer first_result;
  always @(posedge bench.clk) begin
    if(!first_result_seen && !bench.rst && bench.host_valid && bench.host_ready &&
        bench.host_space==2 && bench.host_bank==0 && bench.host_index==0) begin
      #1;
      first_result=result_lane0;
      if(first_result!==208) $fatal(1,"Unexpected first INT4 result %0d",first_result);
      first_result_seen=1;
      $display("PASS first output C[0,0]=%0d",first_result);
    end
  end
endmodule
