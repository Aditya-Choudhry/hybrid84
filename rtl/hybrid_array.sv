// One physical adder per PE. PE(0,0) steers its two adder operands between
// CPU arithmetic and a matrix partial sum plus signed product.
module hybrid_pe #(parameter SCALAR = 0, parameter integer W=84) (
  input wire clk, rst, matrix_mode, packed4, step, write_weight,
  input wire [7:0] weight_in, activation,
  input wire [W-1:0] partial, cpu_a, cpu_b,
  input wire cpu_sub,
  output wire [W-1:0] value,
  output reg [7:0] east,
  output reg [W-1:0] south
);
  reg signed [7:0] weight_reg;
  // Reuse the low product multiplier in both precisions; isolate the
  // second four-bit multiplier unless packed INT4 work is requested.
  wire signed [7:0] lhs = packed4 ? {{4{activation[3]}},activation[3:0]} : activation;
  wire signed [7:0] rhs = packed4 ? {{4{weight_reg[3]}},weight_reg[3:0]} : weight_reg;
  wire signed [15:0] first = lhs * rhs;
  wire signed [3:0] hi_a = packed4 ? activation[7:4] : 4'b0;
  wire signed [7:0] second = hi_a * $signed(weight_reg[7:4]);
  wire signed [15:0] product = first + {{8{second[7]}},second};
  wire use_cpu = SCALAR && !matrix_mode;
  wire [W-1:0] left = use_cpu ? cpu_a : partial;
  wire [W-1:0] right = use_cpu ? (cpu_b ^ {W{cpu_sub}}) : {{(W-16){product[15]}},product};
  assign value = left + right + {{(W-1){1'b0}},(use_cpu && cpu_sub)};
  always @(posedge clk) begin
    if (rst) weight_reg <= 0;
    else if (write_weight) weight_reg <= weight_in;
    if (!rst && step) begin
      east <= activation;
      south <= value;
    end
  end
endmodule

module hybrid_array #(parameter integer N = 2, parameter integer W=84) (
  input wire clk, rst, matrix_mode, packed4,
  input wire [W-1:0] cpu_a, cpu_b,
  input wire cpu_sub,
  output wire [W-1:0] cpu_value,
  input wire weight_write,
  input wire [31:0] weight_index,
  input wire [7:0] weight_data,
  input wire row_valid,
  output wire row_ready,
  input wire [8*N-1:0] row_data,
  output wire out_valid,
  input wire out_ready,
  output wire [W*N-1:0] out_data
);
  localparam integer STAGES = 2*N-1;
  reg [STAGES-1:0] valid;
  assign out_valid = matrix_mode && valid[STAGES-1];
  wire advance = matrix_mode && (!out_valid || out_ready);
  assign row_ready = !rst && advance;
  wire take = row_valid && row_ready;
  wire [STAGES:0] token = {valid,take};
  always @(posedge clk) begin
    if (rst) valid <= 0;
    else if (advance) valid <= token[STAGES-1:0];
  end

  wire [7:0] east [0:N*N-1];
  wire [W-1:0] south [0:N*N-1];
  for (genvar r=0; r<N; r=r+1) begin: rows
    wire [7:0] skew [0:r];
    assign skew[0] = row_data[8*r +: 8];
    for (genvar i=0; i<r; i=i+1) begin: delay_input
      reg [7:0] q;
      always @(posedge clk) if (advance && token[i]) q <= skew[i];
      assign skew[i+1] = q;
    end
    for (genvar c=0; c<N; c=c+1) begin: cols
      localparam integer ID = r*N+c;
      wire [7:0] activation;
      wire [W-1:0] partial, result;
      if (c == 0) assign activation = skew[r];
      else assign activation = east[ID-1];
      if (r == 0) assign partial = 0;
      else assign partial = south[ID-N];
      hybrid_pe #(.SCALAR(ID == 0),.W(W)) pe(
        .clk(clk),.rst(rst),.matrix_mode(matrix_mode),.packed4(packed4),.step(advance && token[r+c]),
        .write_weight(weight_write && weight_index == ID),.weight_in(weight_data),
        .activation(activation),.partial(partial),.cpu_a(cpu_a),.cpu_b(cpu_b),
        .cpu_sub(cpu_sub),.value(result),.east(east[ID]),.south(south[ID]));
      if (ID == 0) assign cpu_value = result;
    end
  end
  for (genvar c=0; c<N; c=c+1) begin: align_output
    wire [W-1:0] delay [0:N-1-c];
    assign delay[0] = south[(N-1)*N+c];
    for (genvar i=0; i<N-1-c; i=i+1) begin: stages
      reg [W-1:0] q;
      always @(posedge clk) if (advance && token[N+c+i]) q <= delay[i];
      assign delay[i+1] = q;
    end
    assign out_data[W*c +: W] = delay[N-1-c];
  end
endmodule
