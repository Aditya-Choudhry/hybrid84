module core_tb #(parameter integer N=2);
  bit clk, rst=1;
  always #5 clk=!clk;
  wire [83:0] imem_pair_addr, mem_addr, trap_pc;
  logic [167:0] imem_pair;
  wire mem_valid, mem_write, mode_sel, row_ready, out_valid, pbit_ready, halted;
  wire [31:0] mem_wdata; wire [3:0] mem_mask,trap_cause;
  logic [31:0] mem_rdata;
  bit mem_ready,row_valid,out_ready,pbit_valid;
  wire pbit_data=1;
  logic [8*N-1:0] row_data;
  wire [84*N-1:0] out_data;
  wire [83:0] simt_imem_pair_addr;
  wire [167:0] simt_imem_pair;
  wire simt_req_valid,simt_req_write,simt_req_ready=1,simt_rsp_valid=0;
  wire [1:0] simt_req_warp,simt_rsp_warp=0;
  wire [2:0] simt_req_bar,simt_rsp_bar=0;
  wire [N-1:0] simt_req_mask;
  wire [84*N-1:0] simt_req_addr,simt_req_data,simt_rsp_data=0;
  bit mx_host_valid;
  wire mx_host_ready,mx_host_reply,mx_host_error;
  bit [1:0] mx_host_space;
  bit [15:0] mx_host_bank,mx_host_index,mx_host_data;
  wire [7:0] mx_host_scale=127;
  wire [63:0] mx_host_result;
  hybrid_core #(.N(N),.MX_N(2),.MX_X(1),.MX_Y(1)) dut(.*);
  byte unsigned rom[0:8191], ram[0:255];
  integer ticks=0, sent=0, received=0, switches=0, fd, size, faults=0;
  assign simt_imem_pair=faults==4 ? {2{84'h3f}} : {2{84'h1c0000}};
  bit last_mode, stalled;
  logic [84*N-1:0] held;
  string path;
  function automatic byte act(input int r, k);
    act=8'(r*79+k*31+128);
  endfunction
  function automatic int nibble(input logic [3:0] v);
    nibble={{28{v[3]}},v};
  endfunction
  function automatic int dot(input int row,col,input bit packed4);
    int total; byte a,b;
    total=0;
    for (int k=0; k<N; k++) begin
      a=act(row,k); b=8'((k*N+col)*67+'h87);
      if (packed4) total+=nibble(a[3:0])*nibble(b[3:0])+nibble(a[7:4])*nibble(b[7:4]);
      else total+=int'(a)*int'(b);
    end
    dot=total;
  endfunction
  function automatic [83:0] load84(input int offset);
    logic [87:0] bits;
    for(int b=0;b<11;b++) bits[8*b+:8]=ram[offset+b];
    load84=bits[83:0];
  endfunction
  always_comb begin
    imem_pair=0;
    for(int b=0;b<21;b++)
      if (imem_pair_addr < 380) imem_pair[b*8+:8]=rom[int'(imem_pair_addr)*21+b];
    mem_rdata=0;
    for(int b=0;b<4;b++)
      if(mem_addr<=252) mem_rdata[8*b+:8]=ram[int'(mem_addr)+b];
    for(int k=0;k<N;k++) row_data[8*k+:8]=act(sent%7,k);
  end
  always @(negedge clk) begin
    mem_ready=ticks%5!=1;
    row_valid=mode_sel && ticks%6!=0;
    out_ready=ticks%9>3;
    pbit_valid=ticks%7==2;
  end
  always @(posedge clk) if (!rst) begin
    ticks++;
    if (ticks>4000) $fatal(1,"execution timeout");
    if (mode_sel && !last_mode) switches++;
    last_mode=mode_sel;
    if (stalled) assert(out_valid && held==out_data);
    stalled=out_valid && !out_ready; held=out_data;
    if(row_valid && row_ready) sent++;
    if(out_valid && out_ready) begin
      for(int j=0;j<N;j++)
        assert($signed(out_data[84*j+:84]) == 84'(dot(received%7,j,received>=7)))
          else $fatal(1,"row %0d col %0d mismatch",received,j);
      received++;
    end
    if(mem_valid && mem_ready && mem_write) begin
      assert(mem_addr <= 252);
      for(int b=0;b<4;b++) if(mem_mask[b]) ram[int'(mem_addr)+b]<=mem_wdata[b*8+:8];
    end
  end
  initial begin
    assert($value$plusargs("image=%s",path));
    fd=$fopen(path,"rb"); assert(fd!=0);
    size=$fread(rom,fd); assert(size>0); $fclose(fd);
    for(int i=0;i<256;i++) ram[i]=8'ha5;
    if ($value$plusargs("fault=%d",faults) && faults>0) begin
      if(faults<=2) imem_patch(0,faults==1 ? 84'h7f : {52'd1,32'h00003003});
      else begin
        imem_patch(0,{(faults==3 ? 52'd5 : faults==5 ? 52'd65 : 52'd1),32'h00000093});
        if(faults<=4) imem_patch(1,84'h0010300b);
        else imem_patch(1,{(faults==6 ? 52'd8 : 52'd0),32'h0000c00b});
      end
    end
    repeat(3) @(negedge clk); rst=0;
    if(faults==0) begin
      mx_host_valid=1; mx_host_data=16'h3838; // E4M3FN 1.0 in both lanes
      @(negedge clk); mx_host_space=1;
      @(negedge clk); mx_host_index=1;
      @(negedge clk); mx_host_valid=0;
    end
    wait(halted); @(negedge clk);
    if(faults>0) begin
      assert(trap_pc==(faults<=2 ? 0 : 1) && trap_cause==(faults==2 ? 4 : 2));
    end else begin
      assert(trap_cause==3 && received==14 && sent==14 && switches==2);
      assert(load84(0)==((84'd1<<80)+(84'd1<<48)+7) && load84(12)==(84'd1<<80));
      assert(ram[11]=='ha5 && ram[23]=='ha5 && ram[24]==8'hf9);
      assert(ram[28]==7 && ram[32]==7 && ram[36]==0 && ram[40]==1 && ram[44]==99 && ram[48]==4);
      assert(ram[52]==1 && ram[56]==0);
      mx_host_space=2; mx_host_index=0; mx_host_valid=1;
      @(negedge clk);
      assert(mx_host_reply && !mx_host_error && mx_host_result=={2{32'h40000000}});
    end
    $display("PASS N=%0d case=%0d cycles=%0d matrix_rows=%0d",N,faults,ticks,received);
    $finish;
  end
  task automatic imem_patch(input int slot,input logic [83:0] inst);
    for(int b=0;b<84;b++) rom[(slot*84+b)/8][(slot*84+b)%8]=inst[b];
  endtask
endmodule
