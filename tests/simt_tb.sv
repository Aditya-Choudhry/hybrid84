module simt_tb;
  localparam LANES=4,WARPS=4;
  bit clk,rst=1,start;
  always #5 clk=!clk;
  logic [83:0] entry_pc=0,warp_base,warp_count,fetch_word;
  wire [83:0] fetch_pc;
  wire busy,done,fault,req_valid,req_write;
  bit req_ready,rsp_valid;
  wire [1:0] req_warp;
  logic [1:0] rsp_warp;
  wire [2:0] req_bar;
  logic [2:0] rsp_bar;
  wire [3:0] req_mask;
  wire [335:0] req_addr,req_data;
  logic [335:0] rsp_data;
  simt84 #(.LANES(LANES),.WARPS(WARPS)) dut(.*);
  byte unsigned rom[0:255];
  logic [167:0] pair_bits;
  int due[4][6], count[2][16],ticks,first,fd,seed=0,serial_ticks;
  int earliest[4],issue_count;
  logic [335:0] replies[4][6];
  logic [83:0] observed[2][16];
  bit held;
  logic [681:0] held_req;
  wire [681:0] payload={req_write,req_warp,req_bar,req_mask,req_addr,req_data};
  string file_name;
  always_comb begin
    pair_bits=0;
    if(fetch_pc<84'd24)
      for(int i=0;i<21;i++) pair_bits[8*i+:8]=rom[(int'(fetch_pc)>>1)*21+i];
    fetch_word=fetch_pc[0] ? pair_bits[167:84] : pair_bits[83:0];
  end
  always @(negedge clk) begin
    if(seed==0) req_ready=ticks%7!=3 && ticks%7!=4;
    else req_ready=((ticks*37+seed*11)^(ticks>>2))%17>4;
    rsp_valid=0; rsp_warp=0; rsp_bar=0; rsp_data=0;
    for(int w=0;w<4;w++) for(int b=0;b<6;b++)
      if(!rsp_valid && due[w][b]!=0 && ticks>=due[w][b]) begin
        rsp_valid=1; rsp_warp=2'(w); rsp_bar=3'(b); rsp_data=replies[w][b];
      end
  end
  always @(posedge clk) if(!rst) begin
    ticks++;
    if(ticks>2000) $fatal(1,"SIMT timeout");
    if(start) for(int w=0;w<4;w++) earliest[w]=0;
    if(dut.fire) begin
      issue_count++;
      if(ticks<earliest[dut.issue_w]) $fatal(1,"encoded stall count violated");
      earliest[dut.issue_w]=ticks+1+int'(dut.inst[25:22]);
      for(int b=0;b<6;b++) if(due[dut.issue_w][b]!=0 &&
          (dut.inst[33+b] || dut.inst[32:30]==3'(b)))
        $fatal(1,"issued before the requested barrier completed");
    end
    if(held && (!req_valid || payload!==held_req)) $fatal(1,"request changed under backpressure");
    held=req_valid && !req_ready; held_req=payload;
    if(rsp_valid) due[rsp_warp][rsp_bar]=0;
    if(req_valid && req_ready) begin
      if(!req_write) begin
        if(due[req_warp][req_bar]!=0) $fatal(1,"tag reused");
        due[req_warp][req_bar]=ticks+(req_bar==0 ? 22 : 6) +
            (seed==0 ? 0 : ((ticks+seed*13)%19));
      end
      for(int l=0;l<4;l++) if(req_mask[l]) begin
        int addr,bank,index;
        addr=int'(req_addr[84*l+:84]);
        if(req_write) begin
          bank=addr>=256 ? 1 : 0;
          index=addr-(bank==1 ? 256 : 128);
          if(index<0 || index>=16) $fatal(1,"bad store");
          count[bank][index]++;
          observed[bank][index]=req_data[84*l+:84];
        end else replies[req_warp][req_bar][84*l+:84]=84'(3*addr+5);
      end
    end
  end
  task automatic launch(input int first_warp,num);
    @(negedge clk); warp_base=84'(first_warp); warp_count=84'(num); start=1;
    @(negedge clk); start=0;
    wait(done); if(fault) $fatal(1,"kernel fault");
  endtask
  initial begin
    void'($value$plusargs("seed=%d",seed));
    if(!$value$plusargs("image=%s",file_name)) $fatal;
    fd=$fopen(file_name,"rb"); if(fd==0 || $fread(rom,fd)==0) $fatal; $fclose(fd);
    repeat(3) @(negedge clk); rst=0;
    for(int parallel_mode=0;parallel_mode<2;parallel_mode++) begin
      for(int i=0;i<16;i++) for(int j=0;j<2;j++) count[j][i]=0;
      first=ticks; issue_count=0;
      if(parallel_mode==0) for(int i=0;i<4;i++) launch(i,1);
      else launch(0,4);
      for(int i=0;i<16;i++) begin
        if(count[0][i]!=1 || observed[0][i]!==84'(6*i+202)) $fatal(1,"bad sum lane %0d",i);
        if(count[1][i]!=1 || observed[1][i] !== (i<3 ? (84'd4<<40)+8 : 84'd3))
          $fatal(1,"bad predicate or reuse lane %0d",i);
      end
      if(issue_count!=56) $fatal(1,"wrong number of warp instructions");
      if(parallel_mode==0) serial_ticks=ticks-first;
      else if(ticks-first>=serial_ticks) $fatal(1,"scheduling regression");
      $display("PASS SIMT seed=%0d active_warps=%0d lanes_total=16 cycles=%0d",seed,parallel_mode==1?4:1,ticks-first);
    end
    $finish;
  end
endmodule
