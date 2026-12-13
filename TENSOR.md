# Wide tensor engine

The default Hybrid84 core has four 16×16 tensor tiles. The scalar CPU launches the whole mesh with an 84-bit instruction. The original scalar, SIMT and streamed matrix interfaces remain available. Tile dimensions are independent of the SIMT lane count. Each tile uses parallel dot-product columns with a registered balanced reduction tree. Activations travel east one registered hop per cycle, and weight programming travels south one registered hop per cycle.

## Compute and memory

Set `MX_N` to a power of two from 2 to 32, `MX_X` and `MX_Y` to the tile columns and rows, and `MX_DEPTH` to the row-bank depth (default 64). The default configuration has two independently read activation banks, four independently written result banks and a stationary weight vector per output column per tile. Each mesh row processes different activation rows. Mesh columns compute different output columns. A block scale travels with its activation or weight vector. The first tile in each mesh row reads one activation vector, then forwards that vector to its eastern neighbor. This reuses the RAM read across output columns.

At full issue rate the default configuration consumes **32 activation payload bytes plus two scale bytes per cycle** and can write **256 result bytes per cycle** across four local banks. One 16×16 tile issues 512 packed INT4 or FP4 MACs per cycle, 256 byte-format MACs or 128 binary16 MACs. These are occupied-pipeline capacities. The true rate depends on bank loading, finite matrix shapes, pipeline fill/drain and result transfer.

| Immediate | Format | Operand layout | Result |
| ---: | --- | --- | --- |
| 0 | Signed INT8 | One per byte | INT32 |
| 1 | Signed INT4 | Two per byte, low nibble first | INT32 |
| 2 | FP4 E2M1 | Two per byte, low nibble first | FP32 |
| 3 | FP8 E4M3FN | One per byte | FP32 |
| 4 | FP8 E5M2 | One per byte | FP32 |
| 5 | FP6 E2M3 | One in low six bits per byte | FP32 |
| 6 | FP6 E3M2 | One in low six bits per byte | FP32 |
| 7 | FP16 binary16 | One per little-endian byte pair | FP32 |

The dispatch selects the precision for a layer or group of tiles. Each activation row and weight column has an independent E8M0 scale. Hardware accumulates the exact unscaled block dot in an 88-bit signed register representation with 48 fractional bits, adds the two scale exponents and rounds once to binary32, nearest-even. The integer modes ignore scales. The float path implements gradual underflow, infinity on overflow, canonical quiet NaN for an invalid product or conflicting infinities, and positive zero for exact cancellation. A scale byte of 127 represents one, and 255 yields NaN. FP6 input uses padded bytes. E2M1 on a 16-byte tile and FP6/FP8 on a 32-byte tile give 32 elements per scale as specified for OCP MX. Other tile/format combinations use their native dot length as a custom scaling block. Longer K dimensions require combining successive block outputs outside the engine. [OCP MX numeric and block formats](https://www.opencompute.org/documents/ocp-microscaling-formats-mx-v1-0-spec-final-pdf)

## Programming the banks

1. With the engine idle, write an activation vector and its scale to bank `y`, indexed by the local row. Write one weight vector and its scale to bank `x`, indexed by the output column within that tile. Weights replicate down each mesh column. The host must initialize every bank entry that the dispatch reads.
2. Issue scalar opcode `0x0b`, function 3 = 4, function 7 = 0. Source register 1 holds rows **per mesh row** (0 through `MX_DEPTH`). The immediate holds the format. Source register 2 is unused. Dispatch waits for all tile writes and returns the row count in the destination register. Zero rows is a no-op. An invalid row count, format or disabled engine raises illegal-instruction trap 2.
3. Read result bank `y*MX_X+x`, indexed by the local row. Bits `32*c +: 32` hold output column `c`. A second launch can reuse resident weights and activations. Result entries are overwritten by the next launch that writes them.

The host port accepts one transfer at a rising edge where `mx_host_valid && mx_host_ready`. Spaces 0, 1 and 2 select activation writes, weight writes and result reads. Each accepted request receives a registered reply on the following cycle. An invalid bank, index or space sets `mx_host_error` and performs no memory operation. The host must consume each reply as it arrives. Setup has an N-byte data bus and an 8-bit scale sideband. Readback returns N four-byte results. The scalar launch has priority over a simultaneous host transfer. Host access resumes when compute finishes. These are synchronous on-chip ports. External RAM integration needs a memory controller or bridge. [RTL integration](rtl/hybrid_core.sv)

## Matched RTL benchmark

All configurations compute the same two signed 32×32 input matrices, check the 1,024 outputs and perform 32,768 useful MACs. The old streamed array took **1,760 cycles** with its dedicated interfaces and an always-ready result sink. The banked configurations below include all input writes, start cycles, compute and result reads. Results from separate K panels are combined by the checker without a cycle charge. The test excludes scalar instruction fetch and off-chip DRAM service.

| Banked configuration | Busy cycles | Dispatches | Full vector port, total cycles | Host payload capped at 16 bytes/cycle, total cycles |
| --- | ---: | ---: | ---: | ---: |
| One 4×4 tile | 1,248 | 32 | 2,560 | 2,560 |
| One 16×16 tile | 82 | 2 | 212 | 404 |
| Four 16×16 tiles | 27 | 1 | 156 | 348 |
| One 32×32 tile | 42 | 1 | 139 | 427 |

Each full port transfers one entire input or result vector per cycle. The 32×32 port is twice as wide as the 16×16 port. The capped test charges extra cycles for each payload vector using a shared 16-byte-per-cycle host budget, with addresses, scales and control on sidebands. It models serialization delay. The four-tile default performs best under this shared budget. The 32×32 tile performs best with its full-width port. The 32×32 INT4 case pads half its K lanes for this input size.

On the four-tile run, 64 setup transfers and 64 result transfers consume 128 of the 156 full-width cycles. In the capped run the 4,096 output bytes alone occupy 256 cycles. This workload is limited primarily by data movement. No physical link rate in GB/s or clock frequency has been established.

Run `python3 tools/test_mx.py` under Linux or WSL for the matrix comparisons, precision switches, addressing checks and 2,889 independently rounded vectors. Run `python3 tools/test_rtl.py` for dispatch, error handling and legacy core tests. Run `yosys -ql build/mx-synthesis.log physical/synth_mx.ys` from the project with the build directory present for generic synthesis. The historical base-core gate diagram uses `physical/synth.ys` with the wide engine disabled.

Generic Yosys synthesis of the default integrated design reported **4,387,118 cells**, including 587,776 multiplexers. This run mapped the inferred RAMs into generic logic as well. SRAM macro substitution and a characterized cell library are needed to estimate 4 nm area, power and timing.

## Proposed direct RAM attachment

In the [physical overview](physical/layout/hybrid84-floorplan.png), four boxes on layer 80 denote the tensor tiles. Layer 81 marks four proposed vertical connection regions at identical coordinates on all three tiers. Their intended use is a compute-to-SRAM path through the control tier. Left-column tiles receive the per-row activation bank reads, and each tile writes a separate result bank. Weight setup uses the mesh's southbound registered links. The actual RTL exposes bank data, address and control signals. A physical design must map the inferred RAMs into SRAM macros and assign these buses, clocks, power and returns to connections in a qualified stack.

Gold is a candidate contact material for those regions. The boxes are illustrative area reservations; their dimensions specify neither bump pitch nor contact count. Metallurgy, bond-stack compatibility, signal integrity, mechanical tolerances, timing and sustained RAM throughput require the packaging design kit, SRAM views, extraction and physical verification. The previous 1 mm² tier outline and thermal inputs are planning assumptions. The new mesh has no verified 4 nm area, power or clock rate.

### Two-tier and three-tier options

The [cross-sections](physical/layout/stack-comparison.png) show both planning alternatives at the same horizontal scale. The three-tier map reserves 1.00 × 1.00 mm per tier. Its four individual tile rectangles occupy 0.114 to 0.116 mm² each. The [two-tier GDS](physical/layout/double-deck/hybrid84-stack.gds) reserves 1.60 × 1.00 mm per tier. It places CPU control and scheduling beside the compute blocks, and the register file beside memory and I/O. The remaining 0.20 mm² on the memory tier is spare. The three-tier option saves 37.5% of the projected die footprint against this two-tier arrangement. Both reserve 3.00 mm² of functional regions summed over their tiers. Package margins, bond keepouts, power distribution, extracted wiring and placed-cell utilization still need implementation.

Run `python tools/compare_stacks.py layout` for the two-tier map and `python3 tools/compare_stacks.py thermal` under WSL for the [HotSpot comparison](physical/stack-comparison.csv). Both geometries use the same nine block powers totaling 0.540 W active, 300 K ambient, a 16×16 grid, and the existing silicon, interfaces and package model. The comparison varies sink-to-ambient resistance between 10 and 30 K/W to show cooling sensitivity. Reported peaks are the highest grid-cell temperature across powered silicon tiers. The two resistance values are scenarios. They do not qualify a particular passive cooler. A fabricated design needs extracted worst-case power, qualified interface resistances and verification against each die's rated junction temperature.
