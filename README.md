# Hybrid84

Hybrid84 is a synthesizable compute core for a proposed 4 nm, three-tier design. The default core includes a **2×2 mesh of 16×16 tensor tiles** with banked RAM, alongside the scalar CPU, signed matrix stream and SIMT warps. Native instructions are **84 bits**. The new mesh performs INT4/INT8 and block-scaled FP4/FP6/FP8/FP16 dot products. It is independent of the 512-core OpenGPU simulator. [Tensor formats, bandwidth and measured results](TENSOR.md)

[Open the three-tier design in KLayout](physical/layout/hybrid84-stack.gds) · [View the labeled floorplan](physical/layout/hybrid84-floorplan.png) · [Instruction fields and interfaces](ISA.md) · [Small GPU kernel](examples/add.simt.json)

Download and open the [interactive tensor replay](examples/hybrid84-replay.html) in a browser to step through the 156-cycle run and inspect the 1,024 outputs.

## Running it

On Windows, [show-modelsim.cmd](show-modelsim.cmd) opens the four-tile tensor demo in ModelSim from `C:\intelFPGA\18.1`. The Wave window shows RAM transactions, the tiles accepting inputs, the tiles writing results and the signed first output. The four-bit masks use T00 as bit 0 and T11 as bit 3. The workload checks all 1,024 entries of a signed INT4 matrix product, then switches to FP8. Run `show-modelsim.cmd /batch` for a console run with its transcript under `build/modelsim-mesh-1`.

On the Windows development machine, double-click **test-hybrid84.cmd**. It runs the scalar, matrix and warp tests in Ubuntu-24.04 under WSL. From a Linux shell in the project, the individual commands are

```sh
python3 tools/test_rtl.py
python3 tools/test_simt.py
python3 tools/bench.py
python3 tools/test_mx.py
mkdir -p build
python3 tools/assemble.py simt examples/add.simt.json build/add.bin
yosys -ql build/synthesis.log physical/synth.ys
python3 tools/gate_view.py
```

The tests require Python 3, Verilator with a C++ toolchain and Icarus Verilog. The assembler uses Python's standard library. The example adds two vectors from element offsets 0 and 64 and stores the result at offset 128. A scalar LAUNCH supplies the kernel entry slot, warp count and base warp ID. The testbench supplies instruction memory and vector data memory. Graphviz renders [the gates driving one processing-element output bit](physical/layout/hybrid84-gates.svg) from the generated netlist.

## Measured performance

### Hybrid84 and RTX 5090 tensor throughput

At full issue, one 16×16 Hybrid84 tile supports 512 dense FP4, 256 FP8 or 128 FP16 multiply-accumulates per cycle. For one RTX 5090 Tensor Core, the corresponding inferred peaks are approximately 512, 128 and 64 MACs per cycle. The NVIDIA figures use its published dense FP32-accumulation rates, 680 Tensor Cores and 2.407 GHz boost clock, counting two arithmetic operations per MAC. Hybrid84 rounds a wide block sum to FP32. Matching the NVIDIA peak per core would require approximately 2.41 GHz for FP4 or 1.20 GHz for FP8 and FP16 at full issue. Hybrid84 has no verified silicon frequency, area or power. [NVIDIA RTX Blackwell architecture, Table 3](https://images.nvidia.cn/aem-dam/Solutions/geforce/blackwell/nvidia-rtx-blackwell-gpu-architecture.pdf#page=46)

The entire four-tile mesh completed 32,768 useful INT4 MACs in 156 simulated cycles with native ports and 348 cycles with a host payload cap of 16 bytes/cycle. At a hypothetical 1 GHz, these workloads would deliver 420 and 188 GOPS, respectively. Neither figure predicts a silicon clock or measures an RTX 5090 running the same workload. [Benchmark methods and results](TENSOR.md)

### RTL benchmarks

| RTL simulation, identical arithmetic per comparison | Baseline | Change | Speedup |
| --- | ---: | ---: | ---: |
| 16 work items, 4 lanes, tagged loads, predicated stores | 149 cycles, four single-warp launches | 66 cycles, one four-warp launch | 2.26× |
| 64×8 times 8×4 signed matrix, 2,048 MACs | 174 array cycles, two INT8 panels | 87 array cycles, one packed INT4 panel | 2.00× |

The warp benchmark retires 56 warp instructions in both configurations. It includes dispatch and completion. The baseline memory model uses load delays of 22 and 6 cycles per tag and periodically blocks requests. Four other deterministic memory schedules also passed, at 162–186 serial cycles and 68–76 interleaved cycles. All 32 stored lane results are checked. The comparison includes the cost of the three extra serial launches.

The matrix benchmark streams all 64 rows with a ready output every cycle and includes loading weights and draining the array. Inputs fit signed INT4 exactly. The checker verifies each output, including both INT8 partials, and combines the two INT8 panels externally. External memory service, scalar launch and external partial-sum reduction are outside this measurement. The 4×4 array accepts four activation bytes per input row in both modes. Packing doubles the arithmetic per transferred byte. End-to-end DRAM bandwidth, full-precision floating-point rates and operating frequency remain unmeasured.

## What the hardware contains

- **Scalar control** has five pipeline stages, 32 registers of 84 bits, integer arithmetic, branches, jumps, load/store, custom dispatch, and terminal traps. The first matrix processing element shares an adder with scalar execution.
- **Matrix execution** uses an N×N weight-stationary array, signed INT8 or two signed INT4 products per cell per step, 84-bit sums, and backpressure on both row streams.
- **Wide tensor execution** has independent tile dimensions, registered activation and weight links, pipelined dot reductions and 88-bit intermediate sums. The default four-tile mesh finished the matched 32×32×32 INT4 test in 156 cycles with the native ports and 348 cycles with a modeled 16-byte-per-cycle host link.
- **SIMT execution** supports up to four resident warps by default, N lanes per warp, one warp instruction issued per cycle, one buffered instruction per warp, six completion barriers per warp, a per-lane predicate mask, and two operand reuse slots per warp. Returns carry a warp ID and barrier ID. RAW and WAW checks also protect code that omits dependency hints. The matrix and SIMT launch interfaces execute separate kernels.
- **Base-core gates** appear in the generated Yosys netlist at `build/hybrid84-gates.v`. The pre-mesh two-lane, 2×2, four-warp synthesis reported 92,706 generic cells, including 42,637 multiplexers. The wide configuration has its own synthesis target in `physical/synth_mx.ys`.

## Physical design and device models

The GDS overview shows the three tiers side by side with the same local coordinates. Each square is an assumed 1 mm × 1 mm floorplan. Tier 1 contains the matrix array, SIMT lanes and stochastic logic. Tier 2 contains scalar control, scheduling and register storage. Tier 3 reserves areas for SRAM, MTJs and optical I/O. The GDS files contain abstract regions and labels. Transistor geometries, resistors, bitcells, a GDDR PHY and vertical bonds require process-specific circuit and layout work.

```sh
python tools/stack.py layout
python tools/preview.py
python3 tools/stack.py thermal
python3 tools/test_pbit.py
```

KLayout's Python package generates and reloads each layout. The PNG renderer also uses Pillow. The thermal and device commands use HotSpot and ngspice, respectively. Set `HOTSPOT` and `NGSPICE` to the executable paths, or use the installed commands. The scripts also recognize the local development cache.

The thermal model takes all dimensions, block powers and material assumptions from [stack.json](physical/stack.json). HotSpot uses a 16×16 grid, three silicon tiers, two inter-tier interfaces and an interface to the cooling package. The compute tier is closest to the spreader. At 300 K ambient, the example 0.540 W active input produced block temperatures of 301.72 K for the AI array, 301.89 K for CPU control and 301.97 K for SRAM. These are steady-state outputs of an assumed power map. They cannot qualify a thermal limit for the hardware. [HotSpot simulator](https://github.com/uvahotspot/HotSpot)

The [p-bit device model](models/pbit.lib) uses thermally activated transitions between two states. The ngspice state voltage represents the ensemble probability. At 300 K, the model yielded 0.2757, 0.5000 and 0.7243 probability of a one for fields of −1, 0 and +1 mT. At zero field, raising temperature from 300 K to 330 K shortened the modeled relaxation time from 1.490 µs to 0.720 µs. The device parameters are illustrative. The RTL samples a synchronous external bit through a ready/valid interface. A physical implementation needs characterized devices, sensing, conditioning and clock-domain crossing.

## Work required for production

The prototype executes straight-line integer SIMT kernels, integer matrix streams and integer or floating-point tensor blocks. A deployable GPU still requires cache and memory-system integration, instruction refill with latency, a physical memory controller and PHY, a host command path and drivers. General-purpose FP32 input arithmetic, divergent SIMT control flow and graphics need additional execution hardware and software. The SIMT register file has undefined contents at dispatch apart from R0. Kernels must initialize registers they read. The current scheduler can block issue globally while the vector memory port holds an unaccepted request.

The [OpenROAD flow configuration](physical/orfs/config.mk) provides a preliminary single-tier integration entry point. In a space-free checkout, set `PLATFORM` to a configured foundry platform and `HYBRID_CLOCK_NS` to a trial period. Pass the absolute config path as `DESIGN_CONFIG` to the OpenROAD-flow-scripts makefile. The SDC constrains the primary clock only. Actual I/O timing budgets, clocks, power intent and inter-tier interfaces belong to the integration. This project has no licensed 4 nm PDK or characterized SRAM, I/O, MTJ and bond libraries. Process mapping, timing closure, post-route power analysis, DFT, DRC/LVS and silicon qualification are outstanding. [OpenROAD flow variables](https://openroad-flow-scripts.readthedocs.io/en/latest/user/FlowVariables.html)

The original requested architecture is preserved in [design-brief.txt](design-brief.txt). The implementation uses a custom 84-bit ISA. NVIDIA SASS and standard RISC-V binaries require different decoders.
