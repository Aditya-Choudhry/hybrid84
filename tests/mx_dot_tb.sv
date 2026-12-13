module mx_dot_tb;
  localparam N=16;
  bit clk,rst=1,in_valid;
  always #5 clk=!clk;
  logic [2:0] fmt;
  logic [127:0] a,b;
  logic [7:0] a_scale,b_scale;
  wire out_valid;
  wire [31:0] result;
  mx_dot #(.N(N)) dut(.*);
  reg [31:0] expected[0:8191],next_expected;
  integer sent=0,got=0,cycles=0,fd,n;
  string path;
  always @(posedge clk) if(!rst) begin
    cycles++;
    if(in_valid) begin expected[sent]=next_expected; sent++; end
    if(out_valid) begin
      if(result!==expected[got]) $fatal(1,"dot %0d: got %08h expected %08h",got,result,expected[got]);
      got++;
    end
    if(cycles>15000) $fatal(1,"timeout");
  end
  initial begin
    if(!$value$plusargs("file=%s",path)) $fatal;
    fd=$fopen(path,"r"); if(!fd) $fatal;
    repeat(2) @(negedge clk); rst=0;
    while(!$feof(fd)) begin
      n=$fscanf(fd,"%h %h %h %h %h %h\n",fmt,a,b,a_scale,b_scale,next_expected);
      if(n==6) begin
        in_valid=1; @(negedge clk); in_valid=0;
        if(sent%11==0) @(negedge clk);
      end else if(!$feof(fd)) $fatal(1,"bad vector");
    end
    wait(got==sent); $display("PASS %0d independently rounded block dots",got); $finish;
  end
endmodule
