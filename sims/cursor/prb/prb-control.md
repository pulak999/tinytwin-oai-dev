# PRB-Level Frequency-Domain Control Loops

This document details the control mechanisms that **directly depend on frequency-domain channel structure**. These loops operate at PRB/PRG granularity and are foundational—higher-level control loops (MCS adaptation, HARQ, power control, throughput-based scheduling) consume aggregated metrics derived from these decisions.

**Scope**: NR SISO configuration, Phase 1 of reduced channel model development

---

## Executive Summary

| Loop | Input | Output | Granularity | Update Rate |
|------|-------|--------|-------------|-------------|
| **Per-PRG Channel Quality Estimation** | SRS signal | `rb_snr[]`, `wide_band_snr` | Per PRG (4-16 RBs) | SRS period (10-160 slots) |
| **PRB/PRG Blacklisting** | `rb_snr[]` vs threshold | `ulprbbl[]` bitmap | Per PRB | SRS period |
| **Frequency-Domain Resource Selection** | `rballoc_mask[]`, UE demand | `rbStart`, `rbSize` | Per RB | Every slot |
| **Frequency Hopping** | Hopping config, slot | Hop position | 2 positions/slot | Every slot (if enabled) |

---

## 1. Per-PRG Channel Quality Estimation

### 1.1 Purpose

Measure frequency-selective channel quality from SRS (Sounding Reference Signal) to provide per-PRG SNR estimates used for PRB blacklisting and resource allocation decisions.

### 1.2 Control Flow

```mermaid
flowchart TD
    subgraph PHY["PHY Layer (gNB)"]
        A[SRS Reception] --> B[Channel Estimation<br/>per subcarrier]
        B --> C[Signal Power Calculation<br/>per PRG]
        C --> D[Noise Variance Estimation<br/>per PRG]
        D --> E[SNR Calculation<br/>per PRG]
        E --> F["rb_snr[prg] = dB_fixed(signal) - dB_fixed(noise)"]
    end
    
    subgraph AGG["Aggregation"]
        F --> G[Wideband SNR<br/>averaging across PRGs]
        G --> H["wide_band_snr"]
    end
    
    subgraph MAC["MAC Layer"]
        F --> I["nfapi_nr_srs_beamforming_report_t"]
        H --> I
        I --> J[PRB Blacklisting]
        I --> K[Resource Allocation]
        I --> L[TPC Decisions]
    end
    
    style PHY fill:#e1f5ff
    style AGG fill:#fff9c4
    style MAC fill:#ffe1f5
```

### 1.3 Key Variables

| Variable | Type | Location | Description |
|----------|------|----------|-------------|
| `rb_snr[]` | `uint8_t[]` | `nfapi_nr_srs_beamforming_report_t` | Per-PRG SNR (0-255 → -64 to +63.5 dB) |
| `wide_band_snr` | `uint8_t` | `nfapi_nr_srs_beamforming_report_t` | Wideband SNR average |
| `prg_size` | `uint8_t` | `nfapi_nr_srs_beamforming_report_t` | PRG size in RBs (typically 4-16) |
| `num_prgs` | `uint16_t` | `nfapi_nr_srs_beamforming_report_t` | Number of PRGs measured |

### 1.4 SNR Calculation (PHY)

**File:** `openair1/PHY/NR_ESTIMATION/nr_ul_channel_estimation.c`

```c
// Per-PRG signal power from channel estimates
uint32_t signal_power = max(signal_energy_nodc(ch, arr_len), 1);

// Per-PRG noise variance estimation
noise_power_per_rb[rb] = max(
    sum_re2 / n_noise_est - (sum_re / n_noise_est) * (sum_re / n_noise_est) +
    sum_im2 / n_noise_est - (sum_im / n_noise_est) * (sum_im / n_noise_est), 
    1);

// SNR per PRG in dB
snr_per_rb[rb] = dB_fixed(signal_power) - dB_fixed(noise_power_per_rb[rb]);
```

**Equations:**

$$
P_{\text{signal}}[\text{prg}] = \frac{1}{N_{\text{sc}}} \sum_{k \in \text{prg}} |H[k]|^2
$$

$$
\sigma^2_{\text{noise}}[\text{prg}] = E[|n|^2] - |E[n]|^2
$$

$$
\text{SNR}[\text{prg}]_{\text{dB}} = 10 \log_{10}(P_{\text{signal}}) - 10 \log_{10}(\sigma^2_{\text{noise}})
$$

### 1.5 Quantization

The SNR is quantized to 8 bits for FAPI interface:

$$
\text{rb\_snr} = \text{round}\left( \frac{\text{SNR}_{\text{dB}} + 64}{0.5} \right), \quad \text{rb\_snr} \in [0, 255]
$$

Inverse mapping in MAC:

$$
\text{SNR}_{\text{dB}} = \frac{\text{rb\_snr}}{2} - 64
$$

### 1.6 Requirements for Reduced Channel Model

| Property | Requirement | Rationale |
|----------|-------------|-----------|
| Per-PRG SNR variance | Match full model variance | Drives blacklisting threshold |
| Frequency correlation | Preserve coherence bandwidth ratio | Adjacent PRGs should be correlated |
| Wideband SNR accuracy | ±1 dB | Feeds TPC and scheduling |
| Dynamic range | -20 to +40 dB operational | Typical UL SNR range |

---

## 2. PRB/PRG Blacklisting

### 2.1 Purpose

Identify and exclude PRBs with poor channel quality (deep fades) from UL scheduling. This prevents scheduling UEs on RBs where transmissions would likely fail.

### 2.2 Control Flow

```mermaid
flowchart TD
    subgraph INPUT["Inputs"]
        A["rb_snr[prg]<br/>Per-PRG SNR from SRS"]
        B["wide_band_snr<br/>Wideband average"]
        C["ul_prbblack_SNR_threshold<br/>Configured threshold (dB)"]
    end
    
    subgraph DECISION["Blacklisting Decision (per PRB)"]
        A --> D["snr_prg = (rb_snr >> 1) - 64<br/>Convert to dB"]
        B --> E["wide_band_snr_dB = (wide_band_snr >> 1) - 64"]
        D --> F{snr_prg < wide_band_snr_dB<br/>- threshold?}
        E --> F
        C --> F
        F -->|Yes| G["ulprbbl[rb] = 1<br/>BLACKLIST"]
        F -->|No| H["ulprbbl[rb] = 0<br/>AVAILABLE"]
    end
    
    subgraph OUTPUT["Output"]
        G --> I["ulprbbl[] bitmap<br/>Per-PRB blacklist"]
        H --> I
        I --> J[Resource Allocation<br/>excludes blacklisted PRBs]
    end
    
    style INPUT fill:#e1f5ff
    style DECISION fill:#fff9c4
    style OUTPUT fill:#ffe1f5
```

### 2.3 Key Variables

| Variable | Type | Location | Description |
|----------|------|----------|-------------|
| `ulprbbl[]` | `uint8_t[]` | `gNB_MAC_INST` | Per-PRB blacklist bitmap (1=blacklisted) |
| `ul_prbblack_SNR_threshold` | `int` | `gNB_MAC_INST` | Threshold below wideband (dB) |
| `rb_snr[]` | `uint8_t[]` | SRS report | Per-PRG SNR (input) |
| `wide_band_snr` | `uint8_t` | SRS report | Wideband SNR (input) |

### 2.4 Blacklisting Logic

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c`

```c
const int ul_prbblack_SNR_threshold = nr_mac->ul_prbblack_SNR_threshold;
const int wide_band_snr_dB = (nr_srs_bf_report.wide_band_snr >> 1) - 64;

for (int rb = 0; rb < num_rbs; rb++) {
    int prg_idx = rb / nr_srs_bf_report.prg_size;
    int snr = (nr_srs_bf_report.prgs.prg_list[prg_idx].rb_snr >> 1) - 64;
    
    if (snr < wide_band_snr_dB - ul_prbblack_SNR_threshold) {
        ulprbbl[rb] = 1;  // Blacklist this PRB
    }
}
```

**Decision Equation:**

$$
\text{blacklist}[\text{rb}] = 
\begin{cases} 
1 & \text{if } \text{SNR}_{\text{prg}} < \text{SNR}_{\text{wb}} - \Delta_{\text{threshold}} \\
0 & \text{otherwise}
\end{cases}
$$

Where:
- $\text{SNR}_{\text{prg}}$ = Per-PRG SNR in dB
- $\text{SNR}_{\text{wb}}$ = Wideband SNR in dB
- $\Delta_{\text{threshold}}$ = Configured threshold (typically 3-6 dB)

### 2.5 Timing and Update Rate

```mermaid
sequenceDiagram
    participant UE
    participant gNB_PHY as gNB PHY
    participant gNB_MAC as gNB MAC
    participant SCHED as Scheduler
    
    Note over UE,SCHED: SRS Period (e.g., every 40 slots)
    
    UE->>gNB_PHY: SRS Transmission
    gNB_PHY->>gNB_PHY: Channel Estimation
    gNB_PHY->>gNB_MAC: SRS Report (rb_snr[], wide_band_snr)
    gNB_MAC->>gNB_MAC: Update ulprbbl[] bitmap
    
    Note over UE,SCHED: Scheduling Slots (every slot)
    
    loop Every Slot
        SCHED->>gNB_MAC: Get available RBs
        gNB_MAC->>SCHED: rballoc_mask (excludes ulprbbl)
        SCHED->>SCHED: Allocate RBs to UEs
    end
    
    Note over UE,SCHED: Next SRS Period
    
    UE->>gNB_PHY: SRS Transmission
    gNB_PHY->>gNB_MAC: Updated SRS Report
    gNB_MAC->>gNB_MAC: Refresh ulprbbl[] bitmap
```

### 2.6 Requirements for Reduced Channel Model

| Property | Requirement | Rationale |
|----------|-------------|-----------|
| SNR variance across PRGs | Preserve distribution | Determines blacklist count |
| Deep fade probability | Match full model | Frequency selectivity |
| Fade correlation | Preserve coherence bandwidth | Adjacent PRBs fade together |
| Blacklist count | Within ±10% of full model | Validation metric |

---

## 3. Frequency-Domain Resource Selection

### 3.1 Purpose

Allocate available RBs to scheduled UEs, respecting blacklist constraints and contiguity requirements. This determines which frequency resources each UE uses for PUSCH/PDSCH transmission.

### 3.2 Control Flow

```mermaid
flowchart TD
    subgraph INPUT["Inputs"]
        A["vrb_map_UL[]<br/>VRB availability per slot"]
        B["ulprbbl[]<br/>Blacklisted PRBs"]
        C["UE demand<br/>(buffer size, QoS)"]
        D["BWP config<br/>(BWPSize, BWPStart)"]
    end
    
    subgraph MASK["RB Availability Mask Construction"]
        A --> E["rballoc_mask[rb] = vrb_map_UL[rb]"]
        B --> F["rballoc_mask[rb] &= ~ulprbbl[rb]"]
        E --> F
        F --> G["Final rballoc_mask[]<br/>Available RBs for scheduling"]
    end
    
    subgraph ALLOC["RB Allocation Algorithm"]
        G --> H[Find first available RB<br/>rbStart]
        H --> I[Count contiguous RBs<br/>up to UE demand]
        I --> J{Enough RBs?}
        J -->|Yes| K["Allocate (rbStart, rbSize)"]
        J -->|No| L[Skip or reduce allocation]
        K --> M[Mark RBs as used<br/>in vrb_map_UL]
    end
    
    subgraph OUTPUT["Output"]
        K --> N["NR_sched_pusch_t<br/>rbStart, rbSize"]
        N --> O[PHY: PUSCH transmission<br/>on allocated RBs]
    end
    
    style INPUT fill:#e1f5ff
    style MASK fill:#fff9c4
    style ALLOC fill:#c8e6c9
    style OUTPUT fill:#ffe1f5
```

### 3.3 Key Variables

| Variable | Type | Location | Description |
|----------|------|----------|-------------|
| `rballoc_mask[]` | `uint16_t[]` | Local | Per-RB availability bitmap (per symbol) |
| `vrb_map_UL[]` | `uint16_t*[]` | `NR_ServingCellConfigCommon_t` | Virtual RB map for UL |
| `rbStart` | `uint16_t` | `NR_sched_pusch_t` | Starting RB for allocation |
| `rbSize` | `uint16_t` | `NR_sched_pusch_t` | Number of RBs allocated |
| `BWPSize` | `uint16_t` | BWP config | Total RBs in BWP |
| `BWPStart` | `uint16_t` | BWP config | BWP starting offset |

### 3.4 RB Allocation Search

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c`

```c
// Build availability mask (excluding blacklisted PRBs)
for (int rb = 0; rb < n_rb_sched; rb++) {
    rballoc_mask[rb] = vrb_map_UL[rb] & ~ulprbbl[rb];
}

// Find first available RB
int rbStart = 0;
while (rbStart < bwpSize && (rballoc_mask[rbStart] & slbitmap) != slbitmap)
    rbStart++;

// Count contiguous available RBs
int rbSize = 0;
while (rbStart + rbSize < bwpSize && 
       (rballoc_mask[rbStart + rbSize] & slbitmap) == slbitmap &&
       rbSize < max_rbSize)
    rbSize++;

// Allocate to UE
sched_pusch->rbStart = rbStart;
sched_pusch->rbSize = rbSize;
```

### 3.5 Allocation Constraints

```mermaid
flowchart LR
    subgraph CONSTRAINTS["Allocation Constraints"]
        A[Contiguity<br/>RBs must be adjacent]
        B[Blacklist<br/>Exclude ulprbbl=1]
        C[Symbol alignment<br/>slbitmap match]
        D[BWP boundaries<br/>Stay within BWP]
        E[UE capability<br/>Max RB allocation]
    end
    
    subgraph VALID["Valid Allocation"]
        F["rbStart, rbSize"]
        G["All constraints satisfied"]
    end
    
    A --> F
    B --> F
    C --> F
    D --> F
    E --> F
    F --> G
```

### 3.6 Proportional Fair Integration

The RB allocation integrates with the PF scheduler:

```c
// PF coefficient determines UE priority
float coeff_ue = (float)tbs / UE->ul_thr_ue;

// Higher coeff_ue → higher priority → allocated first
// First UE gets best contiguous block
// Subsequent UEs get remaining RBs
```

### 3.7 Requirements for Reduced Channel Model

| Property | Requirement | Rationale |
|----------|-------------|-----------|
| Available RB count | Match after blacklisting | Scheduling capacity |
| Contiguous block sizes | Preserve distribution | Affects TBS calculation |
| RB-to-UE mapping | Same allocation decisions | Scheduling fidelity |

---

## 4. Frequency Hopping

### 4.1 Purpose

Exploit frequency diversity by transmitting on different RBs within a slot or across slots. This mitigates the impact of frequency-selective fading—if one frequency position has a deep fade, the other likely does not.

### 4.2 Control Flow

```mermaid
flowchart TD
    subgraph CONFIG["Configuration"]
        A["pusch_Config->frequencyHopping<br/>RRC configuration"]
        B["frequencyHopping<br/>DCI field"]
        C["pusch_Config->frequencyHoppingOffsetLists<br/>Hop offsets"]
    end
    
    subgraph DECISION["Hopping Decision"]
        A --> D{Hopping<br/>enabled?}
        B --> D
        D -->|No| E["frequency_hopping = 0<br/>Single frequency position"]
        D -->|Yes| F["frequency_hopping = 1<br/>Intra-slot hopping"]
    end
    
    subgraph CALC["Hop Position Calculation"]
        F --> G["Hop 1: rbStart (first half slot)"]
        G --> H["Hop 2: rbStart + offset<br/>(second half slot)"]
        C --> H
    end
    
    subgraph PHY["PHY Transmission"]
        E --> I[PUSCH on rbStart<br/>entire slot]
        H --> J[PUSCH on rbStart<br/>symbols 0-6]
        H --> K[PUSCH on rbStart+offset<br/>symbols 7-13]
    end
    
    style CONFIG fill:#e1f5ff
    style DECISION fill:#fff9c4
    style CALC fill:#c8e6c9
    style PHY fill:#ffe1f5
```

### 4.3 Key Variables

| Variable | Type | Location | Description |
|----------|------|----------|-------------|
| `frequency_hopping` | `uint8_t` | `nfapi_nr_pusch_pdu_t` | Hopping enabled (0/1) |
| `frequencyHopping` | RRC config | `pusch_Config` | Hopping configuration |
| `frequencyHoppingOffsetLists` | RRC config | `pusch_Config` | List of hop offsets |
| `freq_hop_flag` | `uint8_t` | `nfapi_nr_pucch_pdu_t` | PUCCH hopping flag |
| `secondHopPRB` | `uint16_t` | PUCCH resource | Second hop position |

### 4.4 Hopping Offset Calculation

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c`

```c
// Enable hopping based on configuration
if (current_BWP->pusch_Config == NULL || 
    current_BWP->pusch_Config->frequencyHopping == NULL)
    pusch_pdu->frequency_hopping = 0;
else
    pusch_pdu->frequency_hopping = 1;

// Second hop position (when hopping enabled)
// rbStart_hop2 = (rbStart + offset) mod BWPSize
```

### 4.5 Diversity Gain Mechanism

```mermaid
flowchart LR
    subgraph CHANNEL["Frequency-Selective Channel"]
        A["RB 0-10: Good (SNR=20dB)"]
        B["RB 11-20: Deep fade (SNR=5dB)"]
        C["RB 21-30: Good (SNR=18dB)"]
    end
    
    subgraph NO_HOP["Without Hopping"]
        D["UE allocated RB 11-20"]
        E["All symbols in deep fade"]
        F["High BLER"]
    end
    
    subgraph WITH_HOP["With Hopping"]
        G["Hop 1: RB 11-20 (fade)"]
        H["Hop 2: RB 25-34 (good)"]
        I["Average SNR improved"]
        J["Lower BLER"]
    end
    
    CHANNEL --> NO_HOP
    CHANNEL --> WITH_HOP
    
    style B fill:#ffcdd2
    style E fill:#ffcdd2
    style F fill:#ffcdd2
    style G fill:#ffcdd2
    style H fill:#c8e6c9
    style I fill:#c8e6c9
    style J fill:#c8e6c9
```

### 4.6 SRS Frequency Hopping

SRS also uses frequency hopping for wideband channel estimation:

```mermaid
sequenceDiagram
    participant UE
    participant gNB
    
    Note over UE,gNB: SRS Period 1
    UE->>gNB: SRS on RB 0-20
    gNB->>gNB: Estimate H[0:20]
    
    Note over UE,gNB: SRS Period 2
    UE->>gNB: SRS on RB 20-40 (hopped)
    gNB->>gNB: Estimate H[20:40]
    
    Note over UE,gNB: SRS Period 3
    UE->>gNB: SRS on RB 40-60 (hopped)
    gNB->>gNB: Estimate H[40:60]
    
    Note over UE,gNB: Complete wideband estimate
    gNB->>gNB: Combine H[0:60] from all periods
```

### 4.7 Requirements for Reduced Channel Model

| Property | Requirement | Rationale |
|----------|-------------|-----------|
| SNR at hop positions | Different (correlation < 0.5) | Diversity gain requires uncorrelated fading |
| BLER improvement | Match full model gain | Validates diversity mechanism |
| Coherence bandwidth | Preserve relative to hop offset | Determines correlation between hops |

---

## 5. Interaction Between Loops

### 5.1 Control Flow Dependency Graph

```mermaid
flowchart TD
    subgraph L1["Loop 1: Per-PRG Channel Estimation"]
        A[SRS Reception] --> B["rb_snr[], wide_band_snr"]
    end
    
    subgraph L2["Loop 2: PRB Blacklisting"]
        B --> C[Blacklist Decision]
        C --> D["ulprbbl[] bitmap"]
    end
    
    subgraph L3["Loop 3: Resource Selection"]
        D --> E[Build rballoc_mask]
        E --> F[Allocate RBs to UEs]
        F --> G["rbStart, rbSize per UE"]
    end
    
    subgraph L4["Loop 4: Frequency Hopping"]
        G --> H{Hopping enabled?}
        H -->|Yes| I[Calculate hop positions]
        H -->|No| J[Single position]
        I --> K["PUSCH on hop1, hop2"]
        J --> L["PUSCH on rbStart"]
    end
    
    subgraph HIGHER["Higher-Level Loops (Out of Scope)"]
        K --> M[Decoding]
        L --> M
        M --> N[BLER → MCS Adaptation]
        M --> O[TPC]
        M --> P[Throughput → PF Scheduling]
    end
    
    style L1 fill:#e1f5ff
    style L2 fill:#ffe1f5
    style L3 fill:#c8e6c9
    style L4 fill:#fff9c4
    style HIGHER fill:#f5f5f5,stroke-dasharray: 5 5
```

### 5.2 Timing Relationships

```mermaid
gantt
    title Control Loop Update Rates
    dateFormat X
    axisFormat %s
    
    section Per-PRG SNR
    SRS Measurement    :srs1, 0, 40
    SRS Measurement    :srs2, 40, 80
    SRS Measurement    :srs3, 80, 120
    
    section PRB Blacklist
    Update ulprbbl     :bl1, 0, 40
    Update ulprbbl     :bl2, 40, 80
    Update ulprbbl     :bl3, 80, 120
    
    section RB Allocation
    Slot 0 :s0, 0, 1
    Slot 1 :s1, 1, 2
    Slot 2 :s2, 2, 3
    ... :dots, 3, 40
    Slot 40 :s40, 40, 41
    
    section Freq Hopping
    Hop calc (if enabled) :h0, 0, 1
    Hop calc (if enabled) :h1, 1, 2
```

**Timing Summary:**

| Loop | Update Period | Typical Value |
|------|---------------|---------------|
| Per-PRG SNR | SRS period | 10-160 slots (5-80 ms) |
| PRB Blacklist | SRS period | Same as above |
| RB Allocation | Every slot | 0.5-1 ms |
| Frequency Hopping | Every slot (if enabled) | 0.5-1 ms |

---

## 6. Reduced Channel Model Requirements Summary

### 6.1 Must Preserve Exactly

| Requirement | Metric | Tolerance |
|-------------|--------|-----------|
| Per-PRG SNR variance | Variance across PRGs | ±10% |
| Frequency correlation | Correlation between adjacent PRGs | Match coherence BW ratio |
| Blacklist count | Number of blacklisted PRBs | ±10% |
| Available RB distribution | Contiguous block size distribution | KS test p > 0.05 |
| Hop position SNR difference | SNR_hop1 vs SNR_hop2 | Correlation < 0.5 |

### 6.2 Validation Tests

```mermaid
flowchart TD
    A[Run Full Channel Model] --> B[Collect per-PRG SNR traces]
    A --> C[Collect blacklist traces]
    A --> D[Collect RB allocation traces]
    
    E[Run Reduced Channel Model] --> F[Collect per-PRG SNR traces]
    E --> G[Collect blacklist traces]
    E --> H[Collect RB allocation traces]
    
    B --> I[Compare SNR variance]
    F --> I
    
    C --> J[Compare blacklist count]
    G --> J
    
    D --> K[Compare allocation decisions]
    H --> K
    
    I --> L{Pass?}
    J --> L
    K --> L
    
    L -->|Yes| M[Reduced model valid<br/>for PRB-level control]
    L -->|No| N[Adjust reduced model<br/>parameters]
    N --> E
```

### 6.3 Minimum Viable Reduced Model Checklist

- [ ] Per-PRG SNR generation with correct variance
- [ ] Frequency correlation matching coherence bandwidth
- [ ] Blacklisting threshold produces similar blacklist counts
- [ ] Frequency hopping provides diversity gain (uncorrelated SNR at hop positions)
- [ ] RB allocation mask matches full model availability

---

## 7. Code References

### 7.1 Per-PRG SNR Calculation

**File:** `openair1/PHY/NR_ESTIMATION/nr_ul_channel_estimation.c`

### 7.2 PRB Blacklisting

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c` (lines ~1421-1428)

### 7.3 RB Allocation

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c` (lines ~1961-1962)

### 7.4 Frequency Hopping

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c` (lines ~2535-2538)

---

## 8. References

- 3GPP TS 38.214: NR Physical layer procedures for data
- 3GPP TS 38.211: NR Physical channels and modulation
- 3GPP TS 38.212: NR Multiplexing and channel coding
- OAI Source: `openair1/PHY/NR_ESTIMATION/`
- OAI Source: `openair2/LAYER2/NR_MAC_gNB/`
