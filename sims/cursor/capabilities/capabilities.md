# TinyTwin-OAI Simulation Capabilities

This document outlines the available experiments and automation scripts in the `sims/` directory that can be run out-of-the-box.

---

## Overview

The `sims/` directory contains Docker-based 5G RAN/Core simulations built on OpenAirInterface (OAI). The architecture includes:

- **OAI 5G Core Network** (`oai-cn/`) - Complete 5GC with all Network Functions
- **SISO Experiments** (`siso/`) - Single-Input Single-Output RAN experiments  
- **MIMO Experiments** (`mimo/`) - Multi-antenna configuration (basic setup)
- **Traffic Generation** (`traffic/`) - Traffic test scripts

---

## Quick Start Prerequisites

Before running any experiment, ensure you have:

1. Docker and Docker Compose installed
2. Required Docker images built:
   - `tt-gnb:v2` (or `tt-gnb:vRIC` for EdgeRIC experiments)
   - `tt-nrue:v2`
   - `edgeric/v2` (for RIC experiments)
3. Python 3 with dependencies: `numpy`, `matplotlib`

---

## Available Experiments

### 1. TTI (Transmission Time Interval) Experiments

**Location:** `sims/siso/tti_experiments/`

These experiments measure TTI timing performance, MAC-layer metrics (SNR, MCS, CQI, throughput), and generate plots.

#### 1.1 Basic TTI Experiment

**Script:** `tti_experiments.py`

**Description:** Runs a configurable number of UEs with channel modeling (TAP delay), collects TTI timing data, and generates performance plots including CCDF of TTI variation.

**Usage:**
```bash
cd sims/siso/tti_experiments/
python3 tti_experiments.py <num_ues> <num_taps>
```

**Example:**
```bash
python3 tti_experiments.py 3 1  # Run with 3 UEs and 1 TAP
```

**What it does:**
1. Starts the OAI 5G Core Network
2. Spawns gNB (base station) container
3. Dynamically creates and starts UE containers
4. Runs iperf traffic (2Mbps UL/DL per UE)
5. Collects TTI and MAC metrics for ~240 seconds
6. Generates plots in `./plot/ue{N}_{TAP}/`

**Outputs:**
- `tti.txt` - Raw TTI timing data
- `snr.txt` - MAC layer metrics (SNR, MCS, CQI, TPT, ACK)
- `plotting.png` - 8-panel visualization

---

#### 1.2 Multi-UE Experiments with EdgeRIC

**Script:** `tti_2ue_experiments.py`

**Description:** Similar to basic TTI but integrates EdgeRIC (Real-time RAN Intelligent Controller) with Prometheus/Grafana monitoring.

**Usage:**
```bash
cd sims/siso/tti_experiments/
python3 tti_2ue_experiments.py <num_ues> <num_taps>
```

**Example:**
```bash
python3 tti_2ue_experiments.py 2 1  # 2 UEs with EdgeRIC integration
```

**Features:**
- Starts Prometheus and Grafana for real-time monitoring
- Runs EdgeRIC muApp3 for metrics visualization
- Higher traffic load (50Mbps per UE)
- 240-second experiment duration

---

#### 1.3 Multi-UE Experiments (Standard)

**Script:** `tti_multiue_experiments.py`

**Description:** Multi-UE experiment with EdgeRIC, Grafana monitoring, and configurable traffic.

**Usage:**
```bash
cd sims/siso/tti_experiments/
python3 tti_multiue_experiments.py <num_ues> <num_taps>
```

**Example:**
```bash
python3 tti_multiue_experiments.py 4 1  # 4 UEs, 1 TAP delay
```

**Features:**
- 3Mbps DL / 3.5Mbps UL per UE
- EdgeRIC muApp3 Grafana monitoring
- CPU/memory profiling saved to `iperf_cpumem.txt`
- 360-second experiment duration

---

#### 1.4 Demo 1 - Channel Variation Monitoring

**Script:** `tti_multiue_experiments_demo1.py`

**Description:** Demonstrates channel variation effects with pre-configured channel profile and real-time Grafana visualization.

**Usage:**
```bash
cd sims/siso/tti_experiments/
python3 tti_multiue_experiments_demo1.py <num_ues> <num_taps>
```

**Example:**
```bash
python3 tti_multiue_experiments_demo1.py 2 1
```

**Special Features:**
- Uses `channel_clean_demo1.txt` channel profile
- Grafana dashboard for real-time RT-E2 metrics
- 360-second monitoring window

---

#### 1.5 Demo 2 - EdgeRIC Scheduling Control

**Script:** `tti_multiue_experiments_demo2.py`

**Description:** Demonstrates dynamic scheduling weight changes via EdgeRIC during runtime.

**Usage:**
```bash
cd sims/siso/tti_experiments/
python3 tti_multiue_experiments_demo2.py <num_ues> <num_taps>
```

**Example:**
```bash
python3 tti_multiue_experiments_demo2.py 2 1
```

**Special Features:**
- Uses `channel_clean_demo2.txt` channel profile
- Switches scheduling weights mid-experiment:
  - First 130 seconds: `send_weight_demo21.py` weights
  - Next 130 seconds: `send_weight_demo22.py` weights
- Demonstrates RT-E2 policy control

---

#### 1.6 Ping Latency Experiments

**Script:** `ping_experiments.py`

**Description:** Measures round-trip latency using ICMP ping between UEs and external data network.

**Usage:**
```bash
cd sims/siso/tti_experiments/
python3 ping_experiments.py <num_ues> <num_taps>
```

**Example:**
```bash
python3 ping_experiments.py 2 1
```

**Outputs:**
- `dl_ue{N}.txt` - Downlink ping results (ext-dn → UE)
- `ul_ue{N}.txt` - Uplink ping results (UE → ext-dn)

---

### 2. Auto UE Spawner

**Location:** `sims/siso/autoUE/`

**Script:** `auto_ue.py`

**Description:** Utility to dynamically spawn multiple NR-UE containers with configurable TAP delay.

**Usage:**
```bash
cd sims/siso/autoUE/
python3 auto_ue.py <num_ues> <num_taps>
```

**Example:**
```bash
python3 auto_ue.py 5 2  # Spawn 5 UEs with 2 TAP delay
```

**What it does:**
1. Generates `docker-compose.yaml` with UE service definitions
2. Starts each UE container sequentially (with delay for connection stability)
3. UEs connect to gNB at `192.168.70.140`

---

### 3. Traffic Generation

**Location:** `sims/traffic/`

**Script:** `traffic_1ue.sh`

**Description:** Tmux-based script for manual UL/DL traffic generation with a single UE.

**Usage:**
```bash
cd sims/traffic/
./traffic_1ue.sh
```

**What it does:**
1. Creates a tmux session with 3 panes
2. Pane 0: iperf server on ext-dn (UL receiver)
3. Pane 1: iperf client on UE (UL sender, 2Mbps)
4. Pane 2: iperf server on UE (DL receiver)

---

### 4. EdgeRIC μApps

**Location:** `sims/siso/tti_experiments/edgeric-v2/`

EdgeRIC provides real-time RAN intelligent control with three micro-applications:

#### 4.1 muApp1 - DL Scheduling Control

**Description:** Weight-based downlink scheduling with multiple algorithms.

**Supported Algorithms:**
- Max CQI
- Max Weight  
- Proportional Fair (PF)
- Round Robin
- RL (Reinforcement Learning)

**Usage:**
```bash
# Inside edgeric container
redis-server
cd muApp1
redis-cli set scheduling_algorithm "Max CQI"
python3 muApp1_run_DL_scheduling.py
```

**Change Algorithm at Runtime:**
```bash
redis-cli set scheduling_algorithm "RL"  # Switch to RL model
```

---

#### 4.2 muApp2 - RL Training

**Description:** Train PPO agent for throughput maximization.

**Usage:**
```bash
cd muApp2
python3 muApp2_train_RL_DL_scheduling.py
```

**Output:** Trained model saved to `outputs/` folder as `model_best.pt`

---

#### 4.3 muApp3 - Real-time Monitoring

**Description:** Monitor RT-E2 Report/Policy messages with Grafana visualization.

**Usage:**
```bash
cd muApp3
python3 muApp3_monitor_terminal.py   # Terminal output
python3 muApp3_monitor_grafana.py    # Grafana integration
```

---

### 5. Post-Experiment Plotting

**Location:** `sims/siso/tti_experiments/`

| Script | Description |
|--------|-------------|
| `tti_plot.py` | Generate TTI CCDF plots from saved data |
| `tti_plot_all.py` | Batch plot generation for multiple experiments |
| `ping_plot.py` | Visualize ping latency results |
| `cpumem_plot.py` | Plot CPU/memory profiling data |

**Example:**
```bash
python3 tti_plot.py  # Generates tti_variation_ccdf.png
```

---

## Infrastructure Components

### OAI 5G Core Network

**Location:** `sims/oai-cn/`

**Start Core Network:**
```bash
cd sims/oai-cn/
docker compose up -d
```

**Components:**
| Service | IP Address | Description |
|---------|------------|-------------|
| mysql | 192.168.70.131 | Subscriber database |
| oai-nrf | 192.168.70.130 | NF Repository Function |
| oai-amf | 192.168.70.132 | Access & Mobility Management |
| oai-smf | 192.168.70.133 | Session Management |
| oai-upf | 192.168.70.134 | User Plane Function |
| oai-ext-dn | 192.168.70.135 | External Data Network |
| oai-udr | 192.168.70.136 | Unified Data Repository |
| oai-udm | 192.168.70.137 | Unified Data Management |
| oai-ausf | 192.168.70.138 | Authentication Server |
| ims | 192.168.70.139 | IMS (Asterisk) |

---

## Metrics Collected

The experiments collect the following per-UE metrics at TTI granularity:

| Metric | Direction | Description |
|--------|-----------|-------------|
| SNR | UL | Signal-to-Noise Ratio (dB) |
| MCS | UL/DL | Modulation and Coding Scheme |
| CQI | UL | Channel Quality Indicator |
| TPT | UL/DL | Throughput (bytes/TTI) |
| ACK | UL/DL | ACK/NACK status |

---

## Experiment Output Structure

```
sims/siso/tti_experiments/plot/
├── ue{N}_{TAP}/
│   ├── tti.txt           # Raw TTI timestamps
│   ├── snr.txt           # MAC layer metrics
│   ├── plotting.png      # Visualization
│   ├── iperf_cpumem.txt  # Resource usage
│   ├── dl_ue{i}.txt      # DL ping results (ping experiments)
│   └── ul_ue{i}.txt      # UL ping results (ping experiments)
```

---

## Typical Experiment Workflow

1. **Start Core Network:**
   ```bash
   cd sims/oai-cn && docker compose up -d
   ```

2. **Run Experiment:**
   ```bash
   cd sims/siso/tti_experiments
   python3 tti_multiue_experiments.py 4 1
   ```

3. **View Real-time Metrics (if EdgeRIC enabled):**
   - Open Grafana at `http://localhost:3000`

4. **Analyze Results:**
   ```bash
   python3 tti_plot.py
   ```

5. **Cleanup:**
   ```bash
   docker compose down
   cd ../../oai-cn && docker compose down
   ```

---

## Notes

- Experiments run for 240-360 seconds by default
- UE IPs are assigned in range `10.0.0.x`
- gNB is at `192.168.70.140`
- EdgeRIC is at `192.168.70.166`
- All experiments use RF simulator (rfsim) mode
