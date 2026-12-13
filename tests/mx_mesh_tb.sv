// Same signed 32x32x32 GEMM at every mesh size. Count actual accepted host
// transfers, busy intervals and wall cycles. Compare every panel and final sum.
module mx_mesh_tb #(parameter N=16,X=2,Y=2);
  localparam M=32,K=32,C=32,ROWS=M/Y;
  bit clk,rst=1,start,host_valid;
  always #5 clk=!clk;
  logic [2:0] fmt;
  logic [15:0] rows,host_bank,host_index;
  logic [1:0] host_space;
  logic [8*N-1:0] host_data;
  logic [7:0] host_scale;
  wire host_ready,host_reply,host_error,busy,done;
  wire [32*N-1:0] host_result;
  mx_cluster #(.N(N),.X(X),.Y(Y),.DEPTH(M)) dut(.*);
  integer ticks=0,stores=0,reads=0,busy_ticks=0,launches=0;
  integer link_bytes=0;
  integer totals[0:M-1][0:C-1];
  function automatic integer act(input integer r,k);
    act=k>=K ? 0 : (r*3+k*7+1)%16-8;
  endfunction
  function automatic integer wt(input integer k,c);
    wt=k>=K ? 0 : (k*5+c*9+3)%16-8;
  endfunction
  always @(posedge clk) if(!rst) begin
    ticks++;
    if(busy) busy_ticks++;
    if(start) launches++;
    if(host_valid && host_ready) begin
      if(host_space==2) reads++; else stores++;
    end
    if(ticks>50000) $fatal(1,"mesh timeout");
  end
  task automatic access(input int space,bank,idx,input logic [8*N-1:0] data,
                        input int scale,input bit error_expected=0);
    host_valid=1; host_space=2'(space); host_bank=16'(bank); host_index=16'(idx);
    host_data=data; host_scale=8'(scale);
    @(posedge clk); if(!host_ready) $fatal(1,"unexpected host stall");
    @(negedge clk);
    if(!host_reply || host_error!==error_expected) $fatal(1,"host response");
    host_valid=0;
    // Charge the remaining payload beats on a finite-width host link.
    // Scale, address and handshake signals have separate sideband wires.
    if(link_bytes>0) repeat(((space==2 ? 4*N : N)+link_bytes-1)/link_bytes-1) @(negedge clk);
  endtask
  task automatic run(input int mode);
    fmt=3'(mode); rows=ROWS; start=1;
    @(negedge clk); start=0;
    if(!busy || host_ready) $fatal(1,"command did not acquire banks");
    // Hold an invalid transfer during compute and withdraw it before release.
    host_valid=1; host_space=3;
    @(negedge clk);
    if(host_reply) $fatal(1,"busy bank accepted host transfer");
    host_valid=0;
    while(!done) @(negedge clk);
  endtask
  logic [8*N-1:0] payload;
  integer partial,expected,base_cycle;
  initial begin
    if(!$value$plusargs("link_bytes=%d",link_bytes)) link_bytes=0;
    repeat(2) @(negedge clk); rst=0;
    for(int r=0;r<M;r++) for(int c=0;c<C;c++) totals[r][c]=0;
    base_cycle=ticks;
    for(int kb=0;kb<K;kb+=2*N) begin
      for(int y=0;y<Y;y++) for(int r=0;r<ROWS;r++) begin
        for(int k=0;k<N;k++)
          payload[8*k+:8]={4'(act(y*ROWS+r,kb+2*k+1)),4'(act(y*ROWS+r,kb+2*k))};
        access(0,y,r,payload,127);
      end
      for(int cb=0;cb<C;cb+=X*N) begin
        for(int x=0;x<X;x++) for(int c=0;c<N;c++) begin
          for(int k=0;k<N;k++)
            payload[8*k+:8]={4'(wt(kb+2*k+1,cb+x*N+c)),4'(wt(kb+2*k,cb+x*N+c))};
          access(1,x,c,payload,127);
        end
        run(1);
        for(int y=0;y<Y;y++) for(int x=0;x<X;x++) for(int r=0;r<ROWS;r++) begin
          access(2,y*X+x,r,0,0);
          for(int c=0;c<N;c++) begin
            partial=0;
            for(int k=kb;k<kb+2*N;k++) partial+=act(y*ROWS+r,k)*wt(k,cb+x*N+c);
            if(host_result[32*c+:32]!==32'(partial)) $fatal(1,"INT4 panel mismatch");
            totals[y*ROWS+r][cb+x*N+c]+=partial;
          end
        end
      end
    end
    for(int r=0;r<M;r++) for(int c=0;c<C;c++) begin
      expected=0;
      for(int k=0;k<K;k++) expected+=act(r,k)*wt(k,c);
      if(totals[r][c]!=expected) $fatal(1,"GEMM mismatch");
    end
    $display("PASS matched 32768 MACs N=%0d mesh=%0dx%0d host_limit_B=%0d wall=%0d busy=%0d jobs=%0d load_vectors=%0d result_vectors=%0d",
             N,X,Y,link_bytes,ticks-base_cycle,busy_ticks,launches,stores,reads);
    // Change precision across launches and route distinct scales to every tile.
    for(int y=0;y<Y;y++) for(int r=0;r<ROWS;r++)
      access(0,y,r,{N{8'h38}},125+(y+r)%4);
    for(int x=0;x<X;x++) for(int c=0;c<N;c++)
      access(1,x,c,{N{8'h40}},126+(x+c)%3);
    run(3);
    for(int y=0;y<Y;y++) for(int x=0;x<X;x++) for(int r=0;r<ROWS;r++) begin
      access(2,y*X+x,r,0,0);
      for(int c=0;c<N;c++) begin
        expected=(127+$clog2(N)+1-3+(y+r)%4+(x+c)%3)<<23;
        if(host_result[32*c+:32]!==32'(expected)) $fatal(1,"per-block scale mismatch");
      end
    end
    access(0,Y,0,0,0,1); access(1,0,N,0,0,1); access(2,X*Y,0,0,0,1);
    $display("PASS precision switch, all tile RAMs, and invalid addresses");
    $finish;
  end
endmodule
