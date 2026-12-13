// X tile columns share activations over registered east links. Y tile rows
// share weight loads over registered south links. Results stay in the tile.
module mx_cluster #(parameter integer N=16,X=2,Y=2,DEPTH=64) (
  input wire clk,rst,start,input wire [2:0] fmt,input wire [15:0] rows,
  output reg busy,done,
  input wire host_valid,output wire host_ready,input wire [1:0] host_space,
  input wire [15:0] host_bank,host_index,input wire [8*N-1:0] host_data,
  input wire [7:0] host_scale,output reg host_reply,host_error,
  output reg [32*N-1:0] host_result
);
  localparam AW=DEPTH<=1 ? 1 : $clog2(DEPTH);
  if(N<2 || N>32 || (N & (N-1))!=0 || X<1 || Y<1 || X*Y>65535 || DEPTH<1 || DEPTH>65535)
    initial $error("Invalid tensor mesh dimensions");
  localparam CW=N<=1 ? 1 : $clog2(N);
  reg [15:0] next_row,limit;
  reg [2:0] precision;
  reg [15:0] warmup;
  wire issue=busy && warmup==0 && next_row<limit;
  assign host_ready=!rst && !busy && !start;
  wire accept=host_valid && host_ready;
  wire legal=(host_space==0 && 32'(host_bank)<Y && 32'(host_index)<DEPTH) ||
             (host_space==1 && 32'(host_bank)<X && 32'(host_index)<N) ||
             (host_space==2 && 32'(host_bank)<X*Y && 32'(host_index)<DEPTH);
  wire [X*Y-1:0] final_write;
  wire [32*N-1:0] readback[0:X*Y-1];
  reg [15:0] read_bank;
  always @* begin
    host_result=0;
    for(integer t=0;t<X*Y;t=t+1) if(read_bank==16'(t)) host_result=readback[t];
  end
  always @(posedge clk) begin
    if(rst) begin busy<=0; done<=0; host_reply<=0; host_error<=0; end
    else begin
      done<=0; host_reply<=accept; host_error<=accept && !legal;
      if(accept) read_bank<=host_bank;
      if(start && !busy) begin
        precision<=fmt; limit<=rows; next_row<=0; warmup<=16'(Y);
        busy<=rows!=0; done<=rows==0;
      end else if(busy) begin
        if(warmup!=0) warmup<=warmup-1'b1;
        if(issue) next_row<=next_row+1'b1;
        if(final_write[X*Y-1]) begin busy<=0; done<=1; end
      end
    end
  end
  wire [8*N+7:0] south_data[0:X*Y-1];
  wire [CW-1:0] south_col[0:X*Y-1];
  wire [X*Y-1:0] south_valid;
  for(genvar y=0;y<Y;y=y+1) begin: tile_row
    reg [8*N+7:0] activation_ram[0:DEPTH-1];
    reg [8*N+7:0] a_row;
    reg a_valid;
    always @(posedge clk) begin
      if(accept && legal && host_space==0 && host_bank==16'(y))
        activation_ram[host_index[AW-1:0]]<={host_scale,host_data};
      if(issue) a_row<=activation_ram[next_row[AW-1:0]];
      a_valid<=!rst && issue;
    end
    wire [8*N+7:0] east_data[0:X];
    wire [X:0] east_valid;
    assign east_data[0]=a_row; assign east_valid[0]=a_valid;
    for(genvar x=0;x<X;x=x+1) begin: tile
      localparam ID=y*X+x;
      wire w_valid;
      wire [8*N+7:0] w_payload;
      wire [CW-1:0] w_col;
      if(y==0) begin
        assign w_valid=accept && legal && host_space==1 && host_bank==16'(x);
        assign w_payload={host_scale,host_data}; assign w_col=host_index[CW-1:0];
      end else begin
        assign w_valid=south_valid[ID-X]; assign w_payload=south_data[ID-X];
        assign w_col=south_col[ID-X];
      end
      reg [8*N+7:0] south,east;
      reg [CW-1:0] col_q;
      reg has_weight,has_row;
      always @(posedge clk) begin
        has_weight<=!rst && w_valid; has_row<=!rst && east_valid[x];
        if(w_valid) begin south<=w_payload; col_q<=w_col; end
        if(east_valid[x]) east<=east_data[x];
      end
      assign south_valid[ID]=has_weight; assign south_data[ID]=south; assign south_col[ID]=col_q;
      assign east_valid[x+1]=has_row; assign east_data[x+1]=east;
      wire [32*N-1:0] vector_result;
      wire [N-1:0] valid_result;
      for(genvar c=0;c<N;c=c+1) begin: column
        reg [8*N+7:0] weight;
        always @(posedge clk) if(w_valid && w_col==CW'(c)) weight<=w_payload;
        mx_dot #(.N(N)) dot(.clk,.rst,.in_valid(east_valid[x]),.fmt(precision),
          .a(east_data[x][8*N-1:0]),.b(weight[8*N-1:0]),
          .a_scale(east_data[x][8*N+:8]),.b_scale(weight[8*N+:8]),
          .out_valid(valid_result[c]),.result(vector_result[32*c+:32]));
      end
      reg [15:0] written;
      reg [32*N-1:0] result_ram[0:DEPTH-1], read_q;
      assign final_write[ID]=valid_result[0] && written+16'd1==limit;
      always @(posedge clk) begin
        if(rst || (start && !busy)) written<=0;
        else if(valid_result[0]) begin
          result_ram[written[AW-1:0]]<=vector_result; written<=written+1'b1;
        end
        if(accept && legal && host_space==2 && host_bank==16'(ID))
          read_q<=result_ram[host_index[AW-1:0]];
      end
      assign readback[ID]=read_q;
    end
  end
endmodule
