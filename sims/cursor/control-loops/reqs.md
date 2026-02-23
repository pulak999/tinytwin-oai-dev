# Requirements for Reduced Channel Model

This document specifies what the reduced channel model must conserve to ensure PHY-based control loops behave equivalently to ground truth.

**Scope**: NR SISO configuration

---

## 1. Core Principle

> **The reduced channel model must produce the same control decisions as the full channel model.**

This means MAC-layer scheduling, MCS adaptation, and power control should make identical (or statistically equivalent) decisions regardless of whether the underlying channel is the full model or the reduced model.

---

## 2. Required Outputs from Reduced Channel Model

The reduced channel model must provide these outputs to the MAC layer:

### 2.1 Primary Metrics (Must Match Exactly)

| Metric | Type | Granularity | Range | Update Rate | Used By |
|--------|------|-------------|-------|-------------|---------|
| **UL CQI** | `uint8_t` | Per UE, per PUSCH | 0-255 | Every PUSCH | TPC, UL MCS, UL scheduling |
| **Wideband CQI** | `uint8_t` | Per UE | 0-15 | CSI reporting period | DL MCS, DL scheduling |
| **Decoding Result** | `bool` | Per TB | ACK/NACK | Every TB | BLER calculation, HARQ |
| **RSSI** | `int16_t` | Per UE | dBm | Every PUSCH | Timing, interference |

### 2.2 Secondary Metrics (Statistical Match Acceptable)

| Metric | Type | Granularity | Range | Used By |
|--------|------|-------------|-------|---------|
| **Per-PRG SNR** | `uint8_t[]` | Per PRG (4-16 RBs) | 0-255 | PRB blacklisting |
| **Wideband SNR (SRS)** | `uint8_t` | Per UE | 0-255 | SRS feedback |
| **Timing Advance** | `int16_t` | Per UE | samples | UL synchronization |

---

## 3. Frequency-Domain Requirements

### 3.1 Frequency Selectivity Preservation

The reduced model **must preserve frequency-selective fading characteristics**:

| Property | Requirement | Why |
|----------|-------------|-----|
| **Coherence bandwidth** | Preserve ratio of coherence BW to system BW | Determines frequency selectivity |
| **Per-PRG SNR variance** | Match variance across PRGs | PRB blacklisting uses SNR variation |
| **Frequency correlation** | Preserve correlation between adjacent RBs | Affects contiguous allocation decisions |

**Minimum granularity**: PRG level (typically 4-16 RBs)

```
Full model:     |RB0|RB1|RB2|RB3|RB4|RB5|RB6|RB7|...
                  ↓   ↓   ↓   ↓   ↓   ↓   ↓   ↓
Reduced model:  |----PRG0----|----PRG1----|...
                     SNR_0         SNR_1
```

### 3.2 Frequency Hopping Diversity

Since channels are rarely flat, frequency hopping provides diversity gain. The reduced model must:

| Requirement | Metric | Target |
|-------------|--------|--------|
| Different SNR at hop positions | `SNR_hop1 ≠ SNR_hop2` | Correlation < 0.5 for typical delay spread |
| Diversity gain | BLER improvement with hopping | Match full model improvement |

### 3.3 Wideband vs Subband

| Metric Type | Required Accuracy |
|-------------|-------------------|
| **Wideband CQI** | ±1 CQI index (±2 dB SINR) |
| **Per-PRG SNR** | ±3 dB (for blacklisting threshold) |
| **Wideband SNR** | ±1 dB |

---

## 4. SNR/CQI Accuracy Requirements

### 4.1 UL CQI (ul_cqi)

**Definition**: Uplink channel quality indicator from PUSCH decoding

**Equation** (how MAC interprets it):
```
SNR_dB = (ul_cqi * 0.5) - 64
// ul_cqi = 0   → SNR = -64 dB
// ul_cqi = 128 → SNR = 0 dB
// ul_cqi = 255 → SNR = +63.5 dB
```

**Requirements**:

| Property | Requirement | Rationale |
|----------|-------------|-----------|
| Mean accuracy | ±2 dB | TPC converges to target SNR |
| Variance | Match full model | Affects MCS stability |
| Dynamic range | Support -20 to +40 dB | Typical operational range |
| Update rate | Every PUSCH | Real-time power control |

### 4.2 Wideband CQI (wb_cqi_1tb)

**Definition**: Downlink channel quality for MCS selection

**CQI to SINR mapping** (approximate, Table 5.2.2.1-3 in 38.214):

| CQI | SINR (dB) | MCS (approx) |
|-----|-----------|--------------|
| 1 | -6.7 | 0 |
| 4 | -1.0 | 2 |
| 7 | +4.0 | 9 |
| 10 | +10.0 | 16 |
| 13 | +16.0 | 24 |
| 15 | +22.0 | 28 |

**Requirements**:

| Property | Requirement | Rationale |
|----------|-------------|-----------|
| Mean accuracy | ±1 CQI index | Directly selects MCS |
| Stability | No oscillation > 2 CQI | Prevents MCS ping-pong |
| Range | 1-15 | Full CQI range |

### 4.3 Per-PRG SNR (rb_snr)

**Definition**: Per-PRG SNR from SRS measurement

**Requirements**:

| Property | Requirement | Rationale |
|----------|-------------|-----------|
| Relative accuracy | ±3 dB vs wideband | PRB blacklisting threshold |
| Frequency variation | Preserve variance | Identifies bad PRBs |
| PRG size | Match configured (4-16 RBs) | Same granularity |

---

## 5. BLER Requirements

### 5.1 BLER Accuracy

**Definition**: Block Error Rate = Retransmissions / Total Transmissions

**BLER drives MCS adaptation**. The reduced model must produce the same BLER at a given MCS/SNR combination.

**BLER vs SNR curve requirements**:

| MCS | Target BLER=10% SNR (dB) | Tolerance |
|-----|--------------------------|-----------|
| 0 | -6.0 | ±1.0 dB |
| 9 | +2.0 | ±1.0 dB |
| 16 | +8.0 | ±1.0 dB |
| 24 | +15.0 | ±1.0 dB |
| 28 | +20.0 | ±1.0 dB |

**Equation** (BLER calculation in MAC):
```c
BLER = num_retransmissions / num_scheduled
// Filtered: BLER_new = 0.9 * BLER_old + 0.1 * BLER_window
```

### 5.2 BLER-MCS Feedback Loop

The BLER-MCS adaptation loop must converge similarly:

```
SNR → Decoding → BLER → MCS adjustment → TBS → Decoding (loop)
```

**Requirements**:

| Property | Requirement |
|----------|-------------|
| Convergence time | Within 100 frames (1 second) |
| Steady-state BLER | 1-10% (configurable target) |
| MCS oscillation | ≤2 MCS levels |

---

## 6. Power Control Requirements

### 6.1 TPC Loop

**TPC objective**: Achieve target SNR at gNB

**Equation**:
```c
// TPC command based on SNR error
int snr_error = target_snrx10 - measured_snrx10;
if (snr_error > threshold) tpc = 3;      // +3 dB
else if (snr_error > 0) tpc = 2;         // +1 dB
else if (snr_error > -threshold) tpc = 1; // 0 dB
else tpc = 0;                             // -1 dB
```

**Requirements**:

| Property | Requirement | Rationale |
|----------|-------------|-----------|
| SNR measurement accuracy | ±2 dB | TPC step size is 1-3 dB |
| Loop convergence | < 50 ms | Fast power adaptation |
| Steady-state error | < 3 dB from target | Acceptable SNR deviation |

### 6.2 Power Headroom

**PHR reports remaining UE power margin**

**Requirements**:

| Property | Requirement |
|----------|-------------|
| PHR accuracy | ±2 dB |
| PHR range | -23 to +40 dB |

---

## 7. Scheduling Decision Requirements

### 7.1 Proportional Fair Metric

**PF coefficient**: `coeff = TBS / throughput`

**Requirements**:

| Property | Requirement | Rationale |
|----------|-------------|-----------|
| TBS accuracy | Exact (depends on MCS, RBs) | Deterministic calculation |
| Throughput accuracy | ±10% | IIR filtered, tolerates noise |
| UE ordering | Same priority order | Scheduling fairness |

### 7.2 RB Allocation

**Requirements**:

| Property | Requirement |
|----------|-------------|
| RB availability | Same available RBs |
| Contiguous allocation | Same constraints |
| PRB blacklist | Same blacklisted PRBs |

---

## 8. Timing Requirements

### 8.1 Control Loop Timescales

| Loop | Timescale | Reduced Model Requirement |
|------|-----------|---------------------------|
| TPC | Per slot (0.5-1 ms) | Update every slot |
| MCS adaptation | 10 frames (10 ms) | Update every 10 frames |
| BLER filtering | 10 frames | Match filter constant |
| Throughput filtering | Per slot | Match filter constant (α=0.01) |
| CQI reporting | 5-320 ms (configurable) | Match reporting period |

### 8.2 Feedback Delays

| Feedback | Delay | Requirement |
|----------|-------|-------------|
| HARQ ACK/NACK | K1 slots (1-8) | Must model delay |
| CQI report | Processing + reporting | Must model delay |
| SRS measurement | Processing time | Must model delay |

---

## 9. Statistical Requirements

### 9.1 Distribution Matching

The reduced model should match these statistical properties:

| Property | Distribution | Requirement |
|----------|--------------|-------------|
| SNR | Depends on channel model | Match mean, variance |
| BLER | Depends on SNR, MCS | Match at operating point |
| Throughput | Depends on scheduling | Match mean, 95th percentile |
| CQI | Discrete (0-15) | Match PMF |

### 9.2 Correlation Requirements

| Correlation | Requirement |
|-------------|-------------|
| Time (SNR samples) | Match coherence time |
| Frequency (PRGs) | Match coherence bandwidth |
| UL/DL | Match TDD reciprocity (if applicable) |

---

## 10. Validation Criteria

### 10.1 Equivalence Tests

To validate the reduced model, compare with full model:

| Test | Metric | Pass Criteria |
|------|--------|---------------|
| **MCS distribution** | Histogram of selected MCS | KS test p > 0.05 |
| **BLER accuracy** | BLER at each MCS | Within ±2% absolute |
| **Throughput** | Mean throughput | Within ±5% |
| **TPC convergence** | Steady-state SNR error | < 3 dB |
| **CQI accuracy** | CQI histogram | KS test p > 0.05 |
| **PRB blacklist** | Blacklisted PRB count | Within ±10% |

### 10.2 Regression Tests

| Scenario | Expected Behavior |
|----------|-------------------|
| High SNR | MCS converges to max, BLER < 1% |
| Low SNR | MCS converges to min, BLER ~ 10% |
| Frequency-selective | PRB blacklisting activates |
| Power limited | TPC saturates, BLER increases |

---

## 11. Implementation Checklist

### 11.1 Required Interfaces

```c
// Reduced channel model must provide:

// 1. Per-PUSCH UL CQI
uint8_t get_ul_cqi(int ue_id, int slot);

// 2. Wideband DL CQI
uint8_t get_wb_cqi(int ue_id);

// 3. Decoding result
bool decode_tb(int ue_id, int mcs, int num_rbs, float snr);

// 4. Per-PRG SNR (for SRS)
void get_prg_snr(int ue_id, uint8_t *snr_array, int num_prgs);

// 5. Wideband SNR (for SRS)
uint8_t get_wideband_snr(int ue_id);
```

### 11.2 Configuration Parameters

| Parameter | Description | Typical Value |
|-----------|-------------|---------------|
| `prg_size` | PRG size in RBs | 4-16 |
| `cqi_period` | CQI reporting period | 5-80 slots |
| `srs_period` | SRS transmission period | 10-160 slots |
| `bler_target` | Target BLER for MCS adaptation | 0.1 (10%) |
| `snr_target` | Target SNR for TPC | 10-20 dB |

### 11.3 What Can Be Simplified

| Full Model Feature | Simplification | Impact |
|-------------------|----------------|--------|
| Per-subcarrier fading | Average to PRG level | Negligible if PRG << coherence BW |
| Fast fading (~1 ms) | Slow fading (~10 ms) | Acceptable if control loops are slower |
| Full OFDM processing | SNR-to-BLER mapping | Major speedup, must validate BLER curves |
| Channel estimation | Perfect CSI at PRG level | Removes estimation error |

---

## 12. Summary: Minimum Viable Reduced Model

**Must implement**:
1. ✅ Wideband SNR/CQI generation (mean + variance matching)
2. ✅ Per-PRG SNR variation (frequency selectivity)
3. ✅ SNR-to-BLER mapping (validated curves)
4. ✅ Frequency hopping diversity gain
5. ✅ Control loop timing (slot-level updates)

**Can defer**:
1. ⏸️ Per-subcarrier resolution
2. ⏸️ Fast fading (if averaged over control loop period)
3. ⏸️ MIMO (SISO only)
4. ⏸️ Multi-cell interference (single cell)

**Success criteria**:
> **Same MCS, same BLER, same throughput** (within statistical tolerance) as full model.
