// Same 64x8 times 8x4 multiply in both formats. Count all weight writes,
// row issues and drain cycles. The checker merges the two INT8 partials.
module array_bench #(parameter MATCHED=0);
  localparam N=4, ROWS=MATCHED!=0 ? 32 : 64;
  bit clk, rst=1, matrix_mode, packed4, weight_write, row_valid;
  wire row_ready, out_valid;
  logic [31:0] weight_index, row_data;
  logic [7:0] weight_data;
  wire [335:0] out_data;
  integer sums[0:ROWS-1][0:N-1];
  integer cycles;
  integer k_base=0,c_base=0;
  hybrid_array #(.N(N)) dut(.clk,.rst,.matrix_mode,.packed4,.cpu_a(84'd0),
    .cpu_b(84'd0),.cpu_sub(1'b0),.cpu_value(),.weight_write,.weight_index,
    .weight_data,.row_valid,.row_ready,.row_data,.out_valid,.out_ready(1'b1),.out_data);
  always #5 clk=!clk;
  function automatic int act(input int i,k);
    if(MATCHED!=0) return (i*3+(k+k_base)*7+1)%16-8;
    return ((7*i+3*k+1)%16)-8;
  endfunction
  function automatic int wt(input int k,j);
    if(MATCHED!=0) return ((k+k_base)*5+(j+c_base)*9+3)%16-8;
    return ((9*k+5*j+2)%16)-8;
  endfunction
  task automatic panel(input int panel_id);
    int sent, recv, value;
    sent=0; recv=0; matrix_mode=0;
    for(int k=0;k<N;k++) for(int j=0;j<N;j++) begin
      weight_write=1; weight_index=k*N+j;
      weight_data=packed4 ? {4'(wt(k+N,j)),4'(wt(k,j))} : 8'(wt(panel_id*N+k,j));
      @(negedge clk); cycles++;
    end
    weight_write=0; matrix_mode=1;
    while(recv<ROWS) begin
      row_valid=sent<ROWS;
      for(int k=0;k<N;k++)
        row_data[8*k+:8]=packed4 ? {4'(act(sent,k+N)),4'(act(sent,k))} : 8'(act(sent,panel_id*N+k));
      @(posedge clk);
      if(row_valid && row_ready) sent++;
      if(out_valid) begin
        for(int j=0;j<N;j++) begin
          value=0;
          for(int k=0;k<(packed4 ? 2*N : N);k++)
            value+=act(recv,panel_id*N+k)*wt(panel_id*N+k,j);
          if($signed(out_data[84*j+:84]) !== 84'(value)) $fatal(1,"partial mismatch");
          sums[recv][j]+=value;
        end
        recv++;
      end
      @(negedge clk); cycles++;
      if(cycles>4000) $fatal(1,"timeout");
    end
    row_valid=0;
  endtask
  initial begin
    repeat(2) @(negedge clk); rst=0;
    if(MATCHED!=0) begin
      packed4=1; cycles=0;
      for(c_base=0;c_base<32;c_base+=N) begin
        for(int i=0;i<ROWS;i++) for(int j=0;j<N;j++) sums[i][j]=0;
        for(k_base=0;k_base<32;k_base+=2*N) panel(0);
        k_base=0;
        for(int i=0;i<ROWS;i++) for(int j=0;j<N;j++) begin
          integer expected;
          expected=0;
          for(int k=0;k<32;k++) expected+=act(i,k)*wt(k,j);
          if(sums[i][j]!=expected) $fatal(1,"legacy GEMM mismatch");
        end
      end
      $display("PASS original streaming 4x4 array: 32768 MACs, %0d cycles",cycles);
      $finish;
    end
    for(int mode=0;mode<2;mode++) begin
      packed4=1'(mode); cycles=0;
      for(int i=0;i<ROWS;i++) for(int j=0;j<N;j++) sums[i][j]=0;
      panel(0);
      if(!packed4) panel(1);
      for(int i=0;i<ROWS;i++) for(int j=0;j<N;j++) begin
        integer expected;
        expected=0;
        for(int k=0;k<2*N;k++) expected+=act(i,k)*wt(k,j);
        if(sums[i][j]!=expected) $fatal(1,"dot mismatch");
      end
      $display("PASS INT%0d same 64x8x4 workload: %0d MACs, %0d array cycles",packed4?4:8,ROWS*2*N*N,cycles);
    end
    $finish;
  end
endmodule
