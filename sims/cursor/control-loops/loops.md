# PHY-Based Control Loops in OpenAirInterface (NR Focus)

This document identifies all PHY-based control loops that operate over frequency bands, with focus on NR and analysis of which loops are pertinent for reduced channel model development.

**Scope**: NR only (SISO configuration). LTE differences noted where relevant.

---

## Executive Summary: Loops Pertinent to Reduced Channel Models

When developing a **reduced channel model** (simplified frequency-domain representation), you need to ensure control loops behave similarly to ground truth. This analysis categorizes loops by their **criticality** for maintaining realistic control behavior.

### Key Insight
A reduced channel model simplifies the **channel representation** (fewer subcarriers, simplified frequency response), but the **control loops** must still make decisions based on frequency-domain measurements. The question is: which loops depend on **fine-grained frequency-domain information** vs. which operate at **higher abstraction levels**?

### Important Note on Frequency Selectivity
Since channels are **rarely flat** in practice, frequency-selective fading is common. This means:
- **Frequency hopping loops become IMPORTANT** (not optional) - they exploit frequency diversity
- **Per-RB measurements matter** - wideband averaging hides important variations
- **Reduced channel models must preserve frequency selectivity** at least at RBG granularity

---

## Control Loop Categories by Pertinence

### 🔴 CRITICAL - Must Preserve Exactly (9 loops for SISO)

These loops **directly depend on frequency-domain channel measurements** and will produce different behavior if the channel model is reduced incorrectly.

---

#### 1. **UL CQI/SINR Measurement** ⭐ MOST CRITICAL

**Purpose**: Measures frequency-domain channel quality from PHY for UL scheduling

**Control Variables** (in `NR_UE_sched_ctrl_t`):

| Variable | Type | Location | Description |
|----------|------|----------|-------------|
| `pusch_snrx10` | `int` | `nr_mac_gNB.h:638` | PUSCH SNR × 10 (dB×10) |
| `pucch_snrx10` | `int` | `nr_mac_gNB.h:639` | PUCCH SNR × 10 (dB×10) |
| `ul_rssi` | `uint16_t` | `nr_mac_gNB.h:640` | UL RSSI measurement |
| `raw_rssi` | `int` | `nr_mac_gNB.h:637` | Raw RSSI from PHY |

**Input from PHY** (FAPI interface):

| Variable | Type | Description |
|----------|------|-------------|
| `ul_cqi` | `uint8_t` | UL CQI (SNR quantized: -64 to +63.5 dB in 0.5 dB steps) |
| `timing_advance` | `int16_t` | Timing advance from PUSCH |
| `rssi` | `int16_t` | RSSI measurement |

**Key Equation** (in `gNB_scheduler_ulsch.c:752`):
```c
UE_scheduling_control->pusch_snrx10 = ul_cqi * 5 - 640 - (txpower_calc * 10);
// ul_cqi: 0-255 maps to -64 to +63.5 dB
// Result: SNR in dB × 10
```

**SRS-based Measurement Variables** (in `nfapi_nr_srs_beamforming_report_t`):

| Variable | Type | Description |
|----------|------|-------------|
| `wide_band_snr` | `uint8_t` | Wideband SNR (0-255, maps to -64 to +63.5 dB) |
| `rb_snr` | `uint8_t` | Per-PRG SNR (frequency-selective!) |
| `prg_size` | `uint8_t` | PRG size (RBs per measurement) |

**What Reduced Model Must Preserve**:
- ✅ Wideband SNR accuracy
- ✅ Per-PRG SNR variation (frequency selectivity)
- ✅ SNR dynamic range (-64 to +63.5 dB)

---

#### 2. **DL CQI Reporting** ⭐ MOST CRITICAL

**Purpose**: UE reports frequency-domain channel quality to gNB for DL scheduling

**Control Variables** (in `struct CRI_RI_LI_PMI_CQI`, `nr_mac_gNB.h:510-520`):

| Variable | Type | Description |
|----------|------|-------------|
| `wb_cqi_1tb` | `uint8_t` | Wideband CQI for TB1 (0-15) |
| `wb_cqi_2tb` | `uint8_t` | Wideband CQI for TB2 (0-15, if applicable) |
| `cqi_table` | `uint8_t` | CQI table index (determines MCS mapping) |
| `cri` | `uint8_t` | CSI-RS Resource Indicator |
| `ri` | `uint8_t` | Rank Indicator (0 for SISO) |

**Stored in** `sched_ctrl->CSI_report.cri_ri_li_pmi_cqi_report`

**CQI to MCS Mapping** (in `gNB_scheduler_uci.c:819`):
```c
sched_ctrl->dl_max_mcs = get_mcs_from_cqi(mcs_table, cqi_Table, cqi_idx);
```

**What Reduced Model Must Preserve**:
- ✅ Wideband CQI accuracy (maps to SINR)
- ✅ CQI dynamic range (0-15, corresponds to ~-6 to +22 dB SINR)
- ⚠️ Note: Subband CQI on PUCCH for NR is **not implemented** in OAI

---

#### 3. **Frequency-Domain User Selection & RB Allocation (PF Scheduler)**

**Purpose**: Allocates RBs to UEs based on proportional fair metric

**Control Variables**:

| Variable | Type | Location | Description |
|----------|------|----------|-------------|
| `dl_thr_ue` | `float` | `NR_UE_info_t` | DL throughput (IIR filtered) |
| `ul_thr_ue` | `float` | `NR_UE_info_t` | UL throughput (IIR filtered) |
| `coeff_ue` | `float` | Local | PF coefficient = TBS / throughput |
| `rballoc_mask` | `uint16_t[]` | Local | Per-RB allocation bitmap |
| `n_rb_sched` | `int` | Local | Number of RBs available for scheduling |

**Scheduling Decision Variables** (in `NR_sched_pdsch_t`, `nr_mac_gNB.h:409-410`):

| Variable | Type | Description |
|----------|------|-------------|
| `rbSize` | `uint16_t` | Number of RBs allocated |
| `rbStart` | `uint16_t` | Starting RB index |
| `mcs` | `uint8_t` | Selected MCS |
| `nrOfLayers` | `uint8_t` | Number of MIMO layers (1 for SISO) |

**PF Algorithm** (in `gNB_scheduler_dlsch.c:1120`):
```c
float coeff_ue = (float) tbs / UE->dl_thr_ue;
// UEs sorted by coeff_ue (highest first)
// Throughput IIR filter: UE->dl_thr_ue = (1 - a) * UE->dl_thr_ue + a * b;
// where a = 0.01, b = current_bytes
```

**What Reduced Model Must Preserve**:
- ✅ Throughput calculation accuracy (depends on successful decoding)
- ✅ TBS calculation (depends on MCS, which depends on CQI)
- ✅ RB availability (rballoc_mask)

---

#### 4. **MCS Adaptation Based on BLER**

**Purpose**: Adapts MCS based on measured BLER to meet target BLER

**Control Variables** (in `NR_bler_stats_t`, `nr_mac_gNB.h:492-497`):

| Variable | Type | Description |
|----------|------|-------------|
| `bler` | `float` | Filtered BLER estimate |
| `mcs` | `uint8_t` | Current MCS |
| `last_frame` | `frame_t` | Frame of last update |
| `rounds[8]` | `uint64_t` | HARQ round counts |

**BLER Options** (in `NR_bler_options_t`, `nr_mac_gNB.h:721-726`):

| Variable | Type | Description |
|----------|------|-------------|
| `upper` | `double` | Upper BLER threshold (increase MCS if below) |
| `lower` | `double` | Lower BLER threshold (decrease MCS if above) |
| `max_mcs` | `uint8_t` | Maximum allowed MCS |
| `harq_round_max` | `uint8_t` | Maximum HARQ rounds |

**BLER Calculation** (in `gNB_scheduler_primitives.c:850-853`):
```c
const int num_dl_sched = (int)(stats->rounds[0] - bler_stats->rounds[0]);
const int num_dl_retx = (int)(stats->rounds[1] - bler_stats->rounds[1]);
const float bler_window = num_dl_sched > 0 ? (float) num_dl_retx / num_dl_sched : bler_stats->bler;
bler_stats->bler = BLER_FILTER * bler_stats->bler + (1 - BLER_FILTER) * bler_window;
// BLER_FILTER = 0.9
```

**MCS Adjustment Logic**:
```c
if (bler_stats->bler < bler_options->lower && old_mcs < max_mcs)
    new_mcs += 1;  // BLER too low, increase MCS
else if (bler_stats->bler > bler_options->upper && old_mcs > 6)
    new_mcs -= 1;  // BLER too high, decrease MCS
```

**What Reduced Model Must Preserve**:
- ✅ Decoding success/failure (determines retransmission count)
- ✅ BLER accuracy (ratio of retransmissions to scheduled)
- ✅ HARQ round counting

---

#### 5. **SRS Scheduling & Measurement**

**Purpose**: Frequency-domain channel sounding for UL channel estimation

**Control Variables** (in `nfapi_nr_srs_beamforming_report_t`):

| Variable | Type | Description |
|----------|------|-------------|
| `wide_band_snr` | `uint8_t` | Wideband SNR estimate |
| `prg_size` | `uint8_t` | PRG size in RBs |
| `num_prgs` | `uint16_t` | Number of PRGs |
| `rb_snr[]` | `uint8_t[]` | Per-PRG SNR (frequency-selective!) |

**SRS Configuration** (in `nfapi_nr_srs_pdu_t`):

| Variable | Type | Description |
|----------|------|-------------|
| `frequency_position` | `uint8_t` | Frequency domain position |
| `frequency_shift` | `uint16_t` | Frequency domain shift |
| `frequency_hopping` | `uint8_t` | Frequency hopping config |
| `bandwidth_index` | `uint8_t` | SRS bandwidth index |

**PRB Blacklisting from SRS** (in `gNB_scheduler_ulsch.c:1421-1428`):
```c
const int ul_prbblack_SNR_threshold = nr_mac->ul_prbblack_SNR_threshold;
for (int rb = 0; rb < num_rbs; rb++) {
    int snr = (nr_srs_bf_report.prgs.prg_list[rb / nr_srs_bf_report.prg_size].rb_snr >> 1) - 64;
    if (snr < wide_band_snr_dB - ul_prbblack_SNR_threshold) {
        ulprbbl[rb] = 1;  // Blacklist this PRB (poor channel quality)
    }
}
```

**What Reduced Model Must Preserve**:
- ✅ Wideband SNR accuracy
- ✅ Per-PRG SNR variation (frequency selectivity!)
- ✅ SNR dynamic range

---

#### 6. **Power Control (TPC)**

**Purpose**: Transmit Power Control based on SNR measurements

**Control Variables** (in `NR_UE_sched_ctrl_t`):

| Variable | Type | Description |
|----------|------|-------------|
| `tpc0` | `uint8_t` | TPC command for PUSCH (0-3) |
| `tpc1` | `uint8_t` | TPC command for PUCCH (0-3) |
| `ph` | `int` | Power headroom (dB) |
| `ph0` | `int` | Power headroom for 1 PRB (dB) |
| `pcmax` | `int` | Max UE transmit power (dBm) |

**TPC Command Mapping** (TPC values 0-3 map to dB adjustments):
- 0: -1 dB
- 1: 0 dB  
- 2: +1 dB
- 3: +3 dB

**TPC Calculation** (in `gNB_scheduler_ulsch.c:744`):
```c
const int target_snrx10 = gNB_mac->pusch_target_snrx10;
UE_scheduling_control->tpc0 = nr_get_tpc(target_snrx10, ul_cqi, 30, txpower_calc);
// Adjusts power to achieve target SNR
```

**Global Power Control Parameters** (in `gNB_MAC_INST`):

| Variable | Type | Description |
|----------|------|-------------|
| `pusch_target_snrx10` | `int` | Target PUSCH SNR × 10 |
| `pucch_target_snrx10` | `int` | Target PUCCH SNR × 10 |

**What Reduced Model Must Preserve**:
- ✅ SNR measurement accuracy (drives TPC decisions)
- ✅ Power headroom reporting (affects scheduling)

---

#### 7. **UE Power Calculation**

**Purpose**: Calculate PUSCH/PUCCH transmit power based on allocated resources

**Control Variables** (in `NR_sched_pusch_t`, `nr_mac_gNB.h:428`):

| Variable | Type | Description |
|----------|------|-------------|
| `phr_txpower_calc` | `int` | Calculated TX power for PHR |
| `rbSize` | `uint16_t` | Number of allocated RBs |
| `mcs` | `uint8_t` | MCS (affects power backoff) |

**Power Calculation** (conceptual):
```c
// P_PUSCH = min(P_CMAX, P0 + alpha*PL + 10*log10(M) + delta_TF + f(i))
// Where M = number of RBs (frequency-domain resource)
// delta_TF depends on MCS and coding rate
```

**delta_TF Calculation** (in `gNB_scheduler_ulsch.c:107-127`):
```c
float delta_tf = 0;
if (nrOfLayers == 1) {
    // BPRE = bits per resource element
    float BPRE = (float)(TBS << 3) / (n_re * Qm);
    float f = pow(2, BPRE * Ks) - 1;
    delta_tf = (10 * log10((f - 1) * beta));
}
```

**What Reduced Model Must Preserve**:
- ✅ RB count (directly affects power calculation)
- ✅ MCS selection (affects delta_TF)

---

#### 8. **RBG Allocation**

**Purpose**: Resource Block Group allocation for frequency-domain scheduling

**Control Variables**:

| Variable | Type | Description |
|----------|------|-------------|
| `rballoc_mask[]` | `uint16_t[]` | Per-RB availability bitmap (per symbol) |
| `vrb_map[]` | `uint16_t[]` | Virtual RB map for DL |
| `vrb_map_UL[]` | `uint16_t*[]` | Virtual RB map for UL |
| `rbStart` | `uint16_t` | Starting RB for allocation |
| `rbSize` | `uint16_t` | Number of RBs allocated |

**RB Allocation Search** (in `gNB_scheduler_ulsch.c:1961-1962`):
```c
while (rbStart < bwpSize && (rballoc_mask[rbStart] & slbitmap) != slbitmap)
    rbStart++;  // Find first available RB
```

**What Reduced Model Must Preserve**:
- ✅ RB availability (which RBs have good channel quality)
- ✅ Contiguous allocation constraints

---

#### 9. **CSI-RS Resource Allocation**

**Purpose**: Frequency-domain reference signal for DL channel measurement

**Control Variables** (in CSI-RS configuration):

| Variable | Type | Description |
|----------|------|-------------|
| `start_rb` | `uint16_t` | Starting RB for CSI-RS |
| `nr_of_rbs` | `uint16_t` | Number of RBs for CSI-RS |
| `freq_density` | `uint8_t` | CSI-RS frequency density |
| `symb_l0` | `uint8_t` | First OFDM symbol |

**What Reduced Model Must Preserve**:
- ✅ CSI-RS frequency-domain coverage
- ✅ Channel response at CSI-RS positions

---

### 🟡 IMPORTANT - Should Preserve (7 loops)

These loops depend on frequency-domain information and **are important because channels are rarely flat**:

---

#### 10. **PUSCH Frequency Hopping**

**Purpose**: Frequency diversity for UL data channel

**Control Variables**:

| Variable | Type | Location | Description |
|----------|------|----------|-------------|
| `frequency_hopping` | `uint8_t` | `nfapi_nr_pusch_pdu_t` | Hopping enabled (0/1) |
| `frequency_hopping_flag` | DCI field | DCI format 0_1 | Hopping flag in DCI |
| `pusch_Config->frequencyHopping` | RRC config | BWP config | Hopping configuration |

**Hopping Decision** (in `gNB_scheduler_ulsch.c:2535-2538`):
```c
if (current_BWP->pusch_Config==NULL || current_BWP->pusch_Config->frequencyHopping==NULL)
    pusch_pdu->frequency_hopping = 0;
else
    pusch_pdu->frequency_hopping = 1;
```

**Why Important**: Provides frequency diversity when channel is frequency-selective. Without hopping, transmissions may consistently hit bad RBs.

**What Reduced Model Must Preserve**:
- ✅ Different channel quality at different frequency positions
- ✅ Diversity gain from hopping

---

#### 11. **PUCCH Frequency Hopping**

**Purpose**: Frequency diversity for UL control channel (ACK/NACK, CSI)

**Control Variables**:

| Variable | Type | Description |
|----------|------|-------------|
| `freq_hop_flag` | `uint8_t` | Intra-slot frequency hopping flag |
| `intraSlotFrequencyHopping` | RRC config | PUCCH resource configuration |
| `secondHopPRB` | `uint16_t` | Second hop PRB position |

**Hopping Configuration** (in `gNB_scheduler_primitives.c:1149-1151`):
```c
pucch_pdu->freq_hop_flag = pucchres->intraSlotFrequencyHopping ? 1 : 0;
```

**Why Important**: Ensures reliable ACK/NACK delivery even with frequency-selective fading.

---

#### 12. **SRS Frequency Hopping**

**Purpose**: Wideband channel estimation through frequency hopping

**Control Variables**:

| Variable | Type | Location | Description |
|----------|------|----------|-------------|
| `frequency_hopping` | `uint8_t` | SRS PDU | SRS hopping pattern (b_hop) |
| `b_hop` | RRC config | SRS resource | Hopping bandwidth |
| `frequency_position` | `uint8_t` | SRS PDU | Current frequency position |

**Hopping Configuration** (in `gNB_scheduler_srs.c:454`):
```c
srs_pdu->frequency_hopping = srs_resource->freqHopping.b_hop;
```

**Why Important**: Allows channel estimation across full bandwidth even with narrow SRS.

---

#### 13. **BWP (Bandwidth Part) Switching**

**Purpose**: Dynamic bandwidth adaptation

**Control Variables**:

| Variable | Type | Description |
|----------|------|-------------|
| `BWPSize` | `uint16_t` | Current BWP size in RBs |
| `BWPStart` | `uint16_t` | BWP starting RB |
| `bwp_id` | `uint8_t` | Active BWP ID |

**Why Important**: Different BWPs may have different channel conditions.

---

#### 14. **DMRS Allocation**

**Purpose**: Frequency-domain reference signal placement for channel estimation

**Control Variables** (in `NR_pusch_dmrs_t`/`NR_pdsch_dmrs_t`):

| Variable | Type | Description |
|----------|------|-------------|
| `N_PRB_DMRS` | `uint16_t` | DMRS density (REs per RB) |
| `num_dmrs_cdm_grps_no_data` | `uint8_t` | CDM groups without data |
| `dmrs_config_type` | `uint8_t` | DMRS configuration type (0 or 1) |
| `ul_dmrs_symb_pos` | `uint16_t` | DMRS symbol positions (bitmap) |

**What Reduced Model Must Preserve**:
- ✅ DMRS overhead calculation (affects TBS)
- ✅ Channel estimation at DMRS positions

---

#### 15. **Rate Matching Around CSI-RS**

**Purpose**: Exclude CSI-RS REs from data transmission

**Why Important**: Affects effective TBS and resource utilization.

---

#### 16. **PRB Bundling**

**Purpose**: Group PRBs for precoding coherence (even in SISO, affects DMRS)

**What to Preserve**: PRB bundling boundaries affect channel estimation.

---

### 🟢 NOT PERTINENT for Reduced Channel Model

These loops don't depend on frequency-domain channel properties:

| Loop | Reason |
|------|--------|
| VRB to PRB Mapping | Mapping logic, not channel-dependent |
| Resource Allocation Type | DCI format selection, static |
| PUCCH Resource Allocation | Control resource selection, not channel measurement |
| PDCCH/CCE Allocation | Control channel allocation, not channel measurement |
| PRACH Frequency Selection | Initial access, not ongoing control |
| PTRS Allocation | Phase tracking (FR2), not needed for FR1 SISO |
| SCS Selection | Static configuration |
| SSB Frequency Selection | Initial synchronization only |
| PMI/Precoding Selection | **Not applicable for SISO** |
| RI Selection | **Not applicable for SISO** |

---

## Summary: Variables for Reduced Channel Model

### Must Provide to MAC Layer (from reduced channel model):

| Variable | Granularity | Range | Used By |
|----------|-------------|-------|---------|
| `ul_cqi` | Per PUSCH | 0-255 (-64 to +63.5 dB) | TPC, MCS, Scheduling |
| `wb_cqi_1tb` | Per UE | 0-15 | DL MCS, Scheduling |
| `rb_snr[]` | Per PRG | 0-255 (-64 to +63.5 dB) | PRB blacklisting |
| `wide_band_snr` | Per UE | 0-255 | SRS feedback |
| ACK/NACK | Per HARQ process | 0/1 | BLER calculation, retransmission |
| Decoding success | Per TB | 0/1 | BLER, throughput |

### Frequency-Domain Granularity Requirements:

| Metric | Minimum Granularity | Why |
|--------|---------------------|-----|
| UL SNR (SRS) | Per PRG (4-16 RBs typical) | PRB blacklisting |
| DL CQI | Wideband (NR limitation) | MCS selection |
| Frequency hopping | 2 positions per slot | Diversity gain |
| RB allocation | Per RB | Scheduling |

### Key Control Flow:

```
Channel → ul_cqi/wb_cqi → MCS selection → TBS → Decoding → BLER → MCS adaptation
                      ↓
                    TPC → TX power → Received SNR → ul_cqi (loop)
                      ↓
                  Scheduling → RB allocation → Throughput → PF coefficient (loop)
```

---

## NR vs LTE Key Differences

| Feature | NR | LTE |
|---------|----|----|
| Subband CQI | Not implemented on PUCCH | Supported (periodic/aperiodic) |
| CQI reporting | CSI-RS based | CRS based |
| SRS usage | Per-PRG SNR available | Per-RB SNR |
| Frequency hopping | Configurable | Always available |
| BWP concept | Supported | Not applicable |
| PRB bundling | Configurable | Fixed |

---

## Recommendations for Reduced Channel Model

### Must Preserve:
1. ✅ **Frequency-selective SNR variation** at PRG granularity (4-16 RBs)
2. ✅ **Wideband CQI accuracy** (maps to SINR, controls MCS)
3. ✅ **Decoding success/failure** (controls BLER → MCS adaptation)
4. ✅ **SNR dynamic range** (-64 to +63.5 dB)

### Can Simplify:
1. ⚠️ **Per-subcarrier fading** → Average to PRG level
2. ⚠️ **Time-varying fast fading** → Slow fading if control loops are slow

### Key Principle:
**The reduced channel model must produce the same control decisions as the full channel model.** This means:
- Same CQI/SNR statistics (mean, variance)
- Same BLER at a given MCS
- Same frequency diversity gain from hopping
