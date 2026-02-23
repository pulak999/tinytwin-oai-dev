# BLER and ACK/NACK Handling in OpenAirInterface (OAI)

This document details how Block Error Rate (BLER) is calculated and how ACK/NACK feedback is generated and processed in OpenAirInterface. Use this to understand and compare ACK/NACK behavior across different channel models.

---

## Overview

BLER represents the ratio of erroneously received transport blocks to total transport blocks. In OAI, ACK/NACK feedback flows through multiple layers:

1. **UE PHY Layer** - PDSCH decoding and CRC check → determines ACK or NACK
2. **UE MAC Layer** - Prepares HARQ feedback for transmission via PUCCH
3. **gNB PHY Layer** - Receives PUCCH with HARQ feedback
4. **gNB MAC Layer** - Processes ACK/NACK, updates statistics, triggers retransmissions

---

## 1. ACK/NACK Generation Flow

### Complete Signal Path

```mermaid
flowchart TD
    subgraph UE["UE SIDE"]
        A[PDSCH Reception] --> B[LDPC Decoding]
        B --> C[CRC Check]
        C --> D{decodeResult<br/>true/false}
        D --> E[update_harq_status<br/>harq_pid, ack_nack]
        E --> F["current_harq->ack = ack_nack<br/>stored"]
        F --> G[get_downlink_ack<br/>Prepare PUCCH ACK payload]
        G --> H[PUCCH Transmission<br/>ACK/NACK]
    end
    
    H --> I[PUCCH Reception]
    
    subgraph gNB["gNB SIDE"]
        I --> J{handle_nr_uci_pucch_0_1<br/>or<br/>handle_nr_uci_pucch_2_3_4}
        J --> K[handle_dl_harq<br/>UE, pid, success]
        K --> L{success?}
        L -->|true| M[finish_nr_dl_harq<br/>transmission done]
        L -->|false| N{round >=<br/>max_rounds?}
        N -->|No| O["harq->round++<br/>Schedule retransmission"]
        N -->|Yes| P[abort_nr_dl_harq<br/>Transmission failed]
        M --> Q["rounds[0]++"]
        O --> R["rounds[round]++"]
        P --> R
        P --> S["errors++"]
    end
    
    style UE fill:#e1f5ff
    style gNB fill:#ffe1f5
    style D fill:#fff9c4
    style L fill:#fff9c4
    style N fill:#fff9c4
```

---

## 2. UE Side: ACK/NACK Determination

### 2.1 PDSCH Decoding and CRC Check

The ACK/NACK is determined by the LDPC decoding result and CRC verification:

**File:** `openair1/PHY/NR_UE_TRANSPORT/nr_dlsch_decoding.c`

```c
// After LDPC decoding of all segments
harq_process->decodeResult = *num_seg_ok == harq_process->C;

// Additional global CRC check for multi-segment TBs
if (harq_process->decodeResult && harq_process->C > 1) {
    int A = dlsch->dlsch_config.TBS;
    if (!check_crc(b, lenWithCrc(1, A), crcType(1, A))) {
        LOG_E(PHY, "LDPC global CRC fails, but individual LDPC CRC succeeded\n");
        harq_process->decodeResult = false;
    }
}

// Final result: true = ACK, false = NACK
if (harq_process->decodeResult) {
    LOG_D(PHY, "DLSCH received ok\n");
    harq_process->status = SCH_IDLE;
} else {
    LOG_D(PHY, "DLSCH received nok\n");
}
```

**Key Structure:**

```c
// File: openair1/PHY/NR_UE_TRANSPORT/nr_transport_ue.h
typedef struct {
  // ... other fields ...
  bool decodeResult;    // HARQ-ACK: true=ACK, false=NACK
  // ...
} NR_DL_UE_HARQ_t;
```

### 2.2 HARQ Status Update in UE MAC

When decoding completes, the PHY notifies MAC:

**File:** `openair2/NR_UE_PHY_INTERFACE/NR_IF_Module.c`

```c
void update_harq_status(NR_UE_MAC_INST_t *mac, uint8_t harq_pid, uint8_t ack_nack)
{
  NR_UE_HARQ_STATUS_t *current_harq = &mac->dl_harq_info[harq_pid];

  if (current_harq->active) {
    LOG_D(PHY, "Updating harq_status for harq_id %d, ack/nak %d\n", harq_pid, ack_nack);
    
    if (mac->ra.ra_state == nrRA_WAIT_CONTENTION_RESOLUTION)
      prepare_msg4_msgb_feedback(mac, harq_pid, ack_nack);
    else {
      current_harq->ack = ack_nack;  // Store the ACK/NACK value
      current_harq->ack_received = true;
    }
  }
}
```

### 2.3 PUCCH ACK/NACK Preparation

The UE MAC prepares the HARQ feedback for PUCCH transmission:

**File:** `openair2/LAYER2/NR_MAC_UE/nr_ue_procedures.c`

```c
bool get_downlink_ack(NR_UE_MAC_INST_t *mac, frame_t frame, int slot, PUCCH_sched_t *pucch)
{
  // ... initialization ...
  
  for (int dl_harq_pid = 0; dl_harq_pid < 16; dl_harq_pid++) {
    NR_UE_HARQ_STATUS_t *current_harq = &mac->dl_harq_info[dl_harq_pid];
    
    if (current_harq->active &&
        current_harq->ul_frame == frame &&
        current_harq->ul_slot == slot) {
      
      // Check if decoding completed
      if (current_harq->ack_received) {
        ack_data[code_word][dai_index] = current_harq->ack;  // 1=ACK, 0=NACK
        current_harq->active = false;
        current_harq->ack_received = false;
      } else {
        ack_data[code_word][dai_index] = 0;  // NACK if decoding not done
      }
      
      number_harq_feedback++;
      LOG_D(NR_MAC, "%4d.%2d Sent %d ack on harq pid %d\n", frame, slot, current_harq->ack, dl_harq_pid);
    }
  }
  
  pucch->ack_payload = reverse_bits(o_ACK, number_harq_feedback);
  pucch->n_harq = number_harq_feedback;
  
  return (number_harq_feedback > 0);
}
```

---

## 3. gNB Side: ACK/NACK Processing

### 3.1 PUCCH UCI Reception

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_uci.c`

#### PUCCH Format 0/1 (1-2 bits):

```c
void handle_nr_uci_pucch_0_1(module_id_t mod_id,
                             frame_t frame,
                             sub_frame_t slot,
                             const nfapi_nr_uci_pucch_pdu_format_0_1_t *uci_01)
{
  // ... find UE ...
  
  if (((uci_01->pduBitmap >> 1) & 0x01)) {  // HARQ info present
    for (int harq_bit = 0; harq_bit < uci_01->harq.num_harq; harq_bit++) {
      const uint8_t harq_value = uci_01->harq.harq_list[harq_bit].harq_value;
      const uint8_t harq_confidence = uci_01->harq.harq_confidence_level;
      
      // harq_value: 0 = ACK, 1 = NACK (inverted convention in FAPI)
      // harq_confidence: 0 = good, 1 = DTX (no signal detected)
      
      const int8_t pid = sched_ctrl->feedback_dl_harq.head;
      LOG_D(NR_MAC, "%4d.%2d bit %d pid %d ack/nack %d\n", frame, slot, harq_bit, pid, harq_value);
      
      // ACK when harq_value == 0 AND confidence == 0
      handle_dl_harq(UE, pid, harq_value == 0 && harq_confidence == 0, harq_round_max);
      
      if (harq_confidence == 1)
        UE->mac_stats.pucch0_DTX++;  // DTX counter
    }
  }
}
```

#### PUCCH Format 2/3/4 (> 2 bits):

```c
void handle_nr_uci_pucch_2_3_4(module_id_t mod_id,
                               frame_t frame,
                               sub_frame_t slot,
                               const nfapi_nr_uci_pucch_pdu_format_2_3_4_t *uci_234)
{
  if ((uci_234->pduBitmap >> 1) & 0x01) {
    for (int harq_bit = 0; harq_bit < uci_234->harq.harq_bit_len; harq_bit++) {
      const int acknack = ((uci_234->harq.harq_payload[harq_bit >> 3]) >> harq_bit) & 0x01;
      
      const int8_t pid = sched_ctrl->feedback_dl_harq.head;
      LOG_D(NR_MAC, "%4d.%2d bit %d pid %d ack/nack %d\n", frame, slot, harq_bit, pid, acknack);
      
      // ACK when CRC OK and acknack bit is 1
      handle_dl_harq(UE, pid, uci_234->harq.harq_crc != 1 && acknack, harq_round_max);
    }
  }
}
```

### 3.2 HARQ Process Management

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_uci.c`

```c
static void handle_dl_harq(NR_UE_info_t *UE,
                           int8_t harq_pid,
                           bool success,          // true=ACK, false=NACK
                           int harq_round_max)
{
  NR_UE_sched_ctrl_t *sched_ctrl = &UE->UE_sched_ctrl;
  NR_UE_harq_t *harq = &sched_ctrl->harq_processes[harq_pid];
  
  harq->feedback_slot = -1;
  harq->is_waiting = false;
  
  if (success) {
    // ACK received - transmission successful
    finish_nr_dl_harq(sched_ctrl, harq_pid);
  } else if (harq->round >= harq_round_max - 1) {
    // NACK and max retransmissions reached - abort
    abort_nr_dl_harq(UE, harq_pid);
    LOG_D(NR_MAC, "retransmission error for UE %04x (total %"PRIu64")\n", 
          UE->rnti, UE->mac_stats.dl.errors);
  } else {
    // NACK - schedule retransmission
    LOG_D(PHY, "NACK for: pid %d, ue %04x\n", harq_pid, UE->rnti);
    add_tail_nr_list(&sched_ctrl->retrans_dl_harq, harq_pid);
    harq->round++;
  }
}
```

---

## 4. BLER Calculation

### 4.1 Statistics Structure

**File:** `openair2/LAYER2/NR_MAC_gNB/nr_mac_gNB.h`

```c
typedef struct NR_mac_dir_stats {
  uint64_t lc_bytes[64];
  uint64_t rounds[8];       // rounds[0] = initial TX, rounds[1-7] = retransmissions
  uint64_t errors;          // Total failed transmissions (after max rounds)
  uint64_t total_bytes;
  uint32_t current_bytes;
  uint64_t total_sdu_bytes;
  uint32_t total_rbs;
  uint32_t total_rbs_retx;
  uint32_t num_mac_sdu;
  uint32_t current_rbs;
} NR_mac_dir_stats_t;

typedef struct NR_bler_stats {
  frame_t last_frame;
  float bler;              // Running average BLER
  uint8_t mcs;             // Current MCS based on BLER
  uint64_t rounds[8];      // Snapshot for BLER window calculation
} NR_bler_stats_t;
```

### 4.2 BLER Computation

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c`

```c
#define BLER_UPDATE_FRAME 10
#define BLER_FILTER 0.9f

int get_mcs_from_bler(const NR_bler_options_t *bler_options,
                      const NR_mac_dir_stats_t *stats,
                      NR_bler_stats_t *bler_stats,
                      int max_mcs,
                      frame_t frame)
{
  // Calculate BLER over a window
  const int num_dl_sched = (int)(stats->rounds[0] - bler_stats->rounds[0]);
  const int num_dl_retx = (int)(stats->rounds[1] - bler_stats->rounds[1]);
  
  // BLER = retransmissions / initial transmissions
  const float bler_window = num_dl_sched > 0 ? (float)num_dl_retx / num_dl_sched : bler_stats->bler;
  
  // IIR filter for smoothing
  bler_stats->bler = BLER_FILTER * bler_stats->bler + (1 - BLER_FILTER) * bler_window;
  
  // MCS adjustment based on BLER thresholds
  int new_mcs = old_mcs;
  if (bler_stats->bler < bler_options->lower && old_mcs < max_mcs && num_dl_sched > 3)
    new_mcs += 1;  // BLER too low → increase MCS
  else if (bler_stats->bler > bler_options->upper && old_mcs > 6)
    new_mcs -= 1;  // BLER too high → decrease MCS
  
  // Save snapshot for next window
  memcpy(bler_stats->rounds, stats->rounds, sizeof(stats->rounds));
  
  LOG_D(MAC, "frame %4d MCS %d -> %d (num_dl_sched %d, num_dl_retx %d, BLER wnd %.3f avg %.6f)\n",
        frame, old_mcs, new_mcs, num_dl_sched, num_dl_retx, bler_window, bler_stats->bler);
  
  return new_mcs;
}
```

**BLER Equation:**

$$
\text{BLER}_{\text{window}} = \frac{\text{rounds}[1]_{\text{current}} - \text{rounds}[1]_{\text{previous}}}{\text{rounds}[0]_{\text{current}} - \text{rounds}[0]_{\text{previous}}}
$$

$$
\text{BLER}_{\text{avg}} = \alpha \cdot \text{BLER}_{\text{avg,prev}} + (1 - \alpha) \cdot \text{BLER}_{\text{window}}
$$

Where:
- $ \alpha = 0.9 $ (IIR filter coefficient)
- $ \text{rounds}[0] $ = Count of initial transmissions (round 0)
- $ \text{rounds}[1] $ = Count of first retransmissions (NACK count)

---

## 5. Monitoring ACK/NACK Behavior

### 5.1 Key Log Points

Add logging at these locations to compare channel model behavior:

#### gNB Side - UCI Handler:

```c
// In gNB_scheduler_uci.c, handle_nr_uci_pucch_0_1()
LOG_I(NR_MAC, "[ACK_MONITOR] %4d.%2d UE %04x pid %d harq_value=%d confidence=%d success=%d\n",
      frame, slot, UE->rnti, pid, harq_value, harq_confidence, 
      harq_value == 0 && harq_confidence == 0);
```

#### gNB Side - HARQ Handler:

```c
// In gNB_scheduler_uci.c, handle_dl_harq()
LOG_I(NR_MAC, "[HARQ_MONITOR] UE %04x pid %d success=%d round=%d\n",
      UE->rnti, harq_pid, success, harq->round);
```

#### Statistics Summary:

```c
// In main.c, dump_mac_stats()
LOG_I(NR_MAC, "[BLER_STATS] UE %04x: rounds=%"PRIu64"/%"PRIu64"/%"PRIu64"/%"PRIu64" errors=%"PRIu64" BLER=%.5f\n",
      UE->rnti,
      stats->dl.rounds[0], stats->dl.rounds[1], stats->dl.rounds[2], stats->dl.rounds[3],
      stats->dl.errors,
      sched_ctrl->dl_bler_stats.bler);
```

### 5.2 Existing Logging Output

The gNB periodically outputs statistics in `main.c`:

```
UE xxxx: dlsch_rounds 1000/50/5/0, dlsch_errors 2, pucch0_DTX 3, BLER 0.05000 MCS (0) 20
UE xxxx: ulsch_rounds 1000/30/2/0, ulsch_errors 1, ulsch_DTX 2, BLER 0.03000 MCS (0) 18
```

**Format interpretation:**
- `dlsch_rounds A/B/C/D`: A=round0 (initial TX), B=round1 (1st retx), C=round2, D=round3
- `BLER`: Running average block error rate
- `pucch0_DTX`: DTX events (no PUCCH detected)

### 5.3 Programmatic Comparison

To compare two channel models, track these metrics per UE:

```c
// Structure for comparison
typedef struct {
  uint64_t total_tx;           // stats->dl.rounds[0]
  uint64_t total_retx;         // sum(stats->dl.rounds[1:])
  uint64_t total_errors;       // stats->dl.errors
  uint64_t dtx_count;          // stats->pucch0_DTX
  float avg_bler;              // sched_ctrl->dl_bler_stats.bler
  float avg_mcs;               // sched_ctrl->dl_bler_stats.mcs
} channel_model_stats_t;
```

**Comparison metrics:**
1. **Total BLER**: `total_errors / total_tx`
2. **Retransmission Rate**: `total_retx / total_tx`  
3. **DTX Rate**: `dtx_count / total_tx`
4. **Average rounds per TB**: `(total_tx + total_retx) / total_tx`

---

## 6. Statistics Location Summary

| Metric | Location | Type | Description |
|--------|----------|------|-------------|
| `rounds[0]` | `UE->mac_stats.dl.rounds[0]` | Counter | Initial transmissions (ACK on round 0) |
| `rounds[1-7]` | `UE->mac_stats.dl.rounds[1-7]` | Counter | Retransmissions by round |
| `errors` | `UE->mac_stats.dl.errors` | Counter | Failed TBs after max rounds |
| `bler` | `sched_ctrl->dl_bler_stats.bler` | Float | Running average BLER |
| `mcs` | `sched_ctrl->dl_bler_stats.mcs` | uint8 | BLER-adapted MCS |
| `pucch0_DTX` | `UE->mac_stats.pucch0_DTX` | Counter | PUCCH DTX events |
| `ulsch_DTX` | `UE->mac_stats.ulsch_DTX` | Counter | ULSCH DTX events |

---

## 7. HARQ Value Conventions

| Layer | ACK Value | NACK Value | DTX |
|-------|-----------|------------|-----|
| UE PHY `decodeResult` | `true` | `false` | N/A |
| UE MAC `current_harq->ack` | `1` | `0` | N/A |
| PUCCH UCI (FAPI) `harq_value` | `0` | `1` | `confidence=1` |
| gNB MAC `success` param | `true` | `false` | `false` |

**Note:** FAPI interface uses inverted convention where ACK=0 and NACK=1.

---

## 8. TinyTwin Logging (Existing)

The TinyTwin experiments already log some HARQ info:

**File:** `sims/siso/tti_experiments/` scripts log to `snr.txt`:

```python
# In tti_experiments.py
fprintf(fpsnr, "UL ACK: %d RNTI: %04x\n", ack, UE->rnti);
```

**File:** Retransmission logging:

```c
// In gNB_scheduler_dlsch.c
fprintf(fpretx, "%d %d\n", num_dl_retx, UE->rnti);
```

---

## 9. Comparing Channel Models

### Recommended Approach:

1. **Run experiment with Channel Model A**, collect:
   - `rounds[0:7]` counters at end
   - BLER time series
   - Per-TTI ACK/NACK log

2. **Run experiment with Channel Model B**, collect same metrics

3. **Compare:**
   ```python
   # Example comparison script
   def compare_channel_models(stats_A, stats_B):
       bler_A = sum(stats_A['rounds'][1:]) / stats_A['rounds'][0]
       bler_B = sum(stats_B['rounds'][1:]) / stats_B['rounds'][0]
       
       print(f"Channel A BLER: {bler_A:.4f}")
       print(f"Channel B BLER: {bler_B:.4f}")
       print(f"BLER Ratio (B/A): {bler_B/bler_A:.2f}")
       
       # Check if ACK/NACK patterns differ significantly
       # using statistical tests on per-TTI data
   ```

### Key Questions to Answer:
- Is retransmission rate significantly different?
- Does BLER converge to similar steady-state values?
- Are DTX events correlated with channel conditions?
- Does MCS adaptation behave similarly?

---

## 10. References

- 3GPP TS 38.213: Physical layer procedures for control
- 3GPP TS 38.321: MAC protocol specification
- 3GPP TS 38.212: Multiplexing and channel coding
- OAI Source: `openair2/LAYER2/NR_MAC_gNB/`
- OAI Source: `openair2/LAYER2/NR_MAC_UE/`
- OAI Source: `openair1/PHY/NR_UE_TRANSPORT/`
