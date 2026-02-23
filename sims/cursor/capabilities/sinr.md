# SINR Calculation in OpenAirInterface (OAI)

This document details how Signal-to-Interference-plus-Noise Ratio (SINR) is calculated in OpenAirInterface, including the relevant equations and code implementations.

---

## Overview

SINR is a critical metric in wireless communications that measures the quality of a received signal. In OAI, SINR/SNR is calculated at multiple layers:

1. **PHY Layer** - Channel estimation based SNR computation
2. **MAC Layer** - UL CQI to SNR mapping for scheduling decisions
3. **Simulation Tools** - Abstraction-based SINR for link-to-system mapping

---

## 1. Basic SINR Definition

The fundamental SINR equation is:

$$
\text{SINR} = \frac{P_{\text{signal}}}{P_{\text{interference}} + P_{\text{noise}}}
$$

In dB:

$$
\text{SINR}_{\text{dB}} = 10 \cdot \log_{10}\left(\frac{P_{\text{signal}}}{P_{\text{interference}} + P_{\text{noise}}}\right)
$$

---

## 2. PHY Layer SINR Calculation

### 2.1 NR gNB UL Measurements

The gNB computes UL SNR from channel estimates in `nr_gnb_measurements()`:

**File:** `openair1/PHY/NR_ESTIMATION/nr_measurements_gNB.c`

```c
void nr_gnb_measurements(PHY_VARS_gNB *gNB,
                         NR_gNB_ULSCH_t *ulsch,
                         NR_gNB_PUSCH *pusch_vars,
                         unsigned char symbol,
                         uint8_t nrOfLayers)
{
  uint32_t rx_power_tot = 0;
  
  // Calculate signal power from channel estimates
  for (int aarx = 0; aarx < fp->nb_antennas_rx; aarx++) {
    rx_power[aarx] = 0;

    for (int aatx = 0; aatx < nrOfLayers; aatx++) {
      rx_spatial_power[aatx][aarx] =
          signal_energy_nodc((c16_t*)&pusch_vars->ul_ch_estimates[aatx * fp->nb_antennas_rx + aarx][ch_offset],
                              N_RB_UL * NR_NB_SC_PER_RB);
      rx_power[aarx] += rx_spatial_power[aatx][aarx];
    }
    rx_power_tot += rx_power[aarx];
  }

  // Wideband CQI = Signal Power (dB) - Noise Power (dB)
  ulsch_measurements->wideband_cqi_tot = dB_fixed2(rx_power_tot, meas->n0_power_tot);
}
```

**Equation:**

$$
\text{CQI}_{\text{wideband}} = 10 \cdot \log_{10}\left(\frac{P_{\text{rx\_total}}}{N_0}\right)
$$

Where:
- $ P_{\text{rx\_total}} = \sum_{\text{rx}} \sum_{\text{tx}} |H_{tx,rx}|^2 $ (total received signal power from channel estimates)
- $ N_0 $ = noise power estimate

### 2.2 SRS-based SNR Calculation

For SRS (Sounding Reference Signal) based measurements:

**File:** `openair1/PHY/NR_ESTIMATION/nr_ul_channel_estimation.c`

```c
// Compute signal power
uint32_t signal_power = max(signal_energy_nodc(ch, arr_len), 1);

// Compute noise power per RB using variance estimation
noise_power_per_rb[rb] = max(
    sum_re2 / n_noise_est - (sum_re / n_noise_est) * (sum_re / n_noise_est) +
    sum_im2 / n_noise_est - (sum_im / n_noise_est) * (sum_im / n_noise_est), 
    1);

// SNR per RB in dB
snr_per_rb[rb] = dB_fixed(signal_power) - dB_fixed(noise_power_per_rb[rb]);

// Wideband SNR
const uint32_t noise_power = max(signal_energy_nodc(noise, arr_len), 1);
*snr = dB_fixed(signal_power) - dB_fixed(noise_power);
```

**Noise Variance Estimation:**

$$
\sigma^2_{\text{noise}} = E[|n|^2] - |E[n]|^2 = \frac{1}{N}\sum|n_i|^2 - \left|\frac{1}{N}\sum n_i\right|^2
$$

**Per-RB SNR:**

$$
\text{SNR}_{\text{rb}}[\text{dB}] = 10 \cdot \log_{10}(P_{\text{signal}}) - 10 \cdot \log_{10}(\sigma^2_{\text{noise,rb}})
$$

---

## 3. MAC Layer SNR Computation

### 3.1 UL CQI to SNR Mapping

The MAC layer converts the PHY-reported `ul_cqi` to SNR using a linear mapping:

**File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c`

```c
// SNR depends on CQI
// ul_cqi is quantized to 8 bits: -64 ... 63.5 dB in 0.5 dB steps
UE_scheduling_control->pusch_snrx10 = ul_cqi * 5 - 640 - (txpower_calc * 10);
```

**Equation:**

$$
\text{SNR}_{\times 10} = \text{ul\_cqi} \times 5 - 640 - P_{\text{tx\_calc}} \times 10
$$

Converting to dB:

$$
\text{SNR}_{\text{dB}} = \frac{\text{ul\_cqi} \times 0.5 - 64 - P_{\text{tx\_calc}}}{1} = 0.5 \times \text{ul\_cqi} - 64 - P_{\text{tx\_calc}}
$$

Where:
- `ul_cqi`: 8-bit quantized CQI value (0-255)
- `txpower_calc`: Transmit power calculation from PHR (Power Headroom Report)

### 3.2 PUCCH SNR

For PUCCH (Physical Uplink Control Channel):

```c
sched_ctrl->pucch_snrx10 = uci_01->ul_cqi * 5 - 640;
```

$$
\text{SNR}_{\text{PUCCH}} = 0.5 \times \text{ul\_cqi} - 64 \text{ dB}
$$

---

## 4. Signal Energy Functions

### 4.1 Signal Energy without DC

**File:** `openair1/PHY/TOOLS/signal_energy.c`

```c
uint32_t signal_energy_nodc(const c16_t *input, uint32_t length)
{
  simde__m128 mm0 = simde_mm_setzero_ps();

  // SIMD accumulation of |sample|^2
  for (int32_t i = 0; i < (length >> 2); i++) {
    simde__m128i in = simde_mm_loadu_si128((simde__m128i *)input);
    mm0 = simde_mm_add_ps(mm0, simde_mm_cvtepi32_ps(simde_mm_madd_epi16(in, in)));
    input += 4;
  }

  // Handle leftover samples
  float leftover_sum = 0;
  for (int32_t i = 0; i < lefover_count; i++) {
    leftover_sum += leftover_input[i].r * leftover_input[i].r + 
                    leftover_input[i].i * leftover_input[i].i;
  }

  // Average power
  return (uint32_t)((sums[0] + sums[1] + sums[2] + sums[3] + leftover_sum) / (float)length);
}
```

**Equation:**

$$
P = \frac{1}{N} \sum_{i=0}^{N-1} \left( |x_{\text{re},i}|^2 + |x_{\text{im},i}|^2 \right) = \frac{1}{N} \sum_{i=0}^{N-1} |x_i|^2
$$

### 4.2 dB Conversion Functions

**File:** `openair1/PHY/TOOLS/dB_routines.c`

```c
int8_t dB_fixed(uint32_t x)
{
  int8_t dB_power = 0;
  if (x == 0) {
    dB_power = 0;
  } else {
    // Use lookup table for efficient dB computation
    while (x >= 256) { x >>= 4; dB_power += 12; }
    dB_power += dB_table[x];
  }
  return dB_power;
}

int8_t dB_fixed2(uint32_t x, uint32_t y)
{
  if ((x > 0) && (y > 0))
    if (x > y)
      return dB_fixed(x/y);
    else
      return -dB_fixed(y/x);
  // Handle edge cases...
}
```

---

## 5. Simulation-Level SINR Calculation

### 5.1 Generic SINR with Interference

**File:** `openair1/SIMULATION/TOOLS/abstraction.c`

```c
double compute_sinr(channel_desc_t *desc,
                    channel_desc_t *desc_i1,
                    channel_desc_t *desc_i2,
                    double snr_dB, double snr_i1_dB, double snr_i2_dB,
                    uint16_t nb_rb) 
{
  double avg_sinr;
  double snr = pow(10.0, 0.1 * snr_dB);
  double snr_i1 = pow(10.0, 0.1 * snr_i1_dB);
  double snr_i2 = pow(10.0, 0.1 * snr_i2_dB);
  
  avg_sinr = 0.0;
  
  for (f = 0; f < 2 * nb_rb; f++) {
    S = 0.0;
    
    // Sum signal power across all TX-RX antenna pairs
    for (aarx = 0; aarx < desc->nb_rx; aarx++) {
      for (aatx = 0; aatx < desc->nb_tx; aatx++) {
        S += (desc->chF[aarx+(aatx*desc->nb_rx)][f].r * desc->chF[aarx+(aatx*desc->nb_rx)][f].r +
              desc->chF[aarx+(aatx*desc->nb_rx)][f].i * desc->chF[aarx+(aatx*desc->nb_rx)][f].i);
      }
    }
    
    // SINR calculation with interference
    avg_sinr += (snr * S / (desc->nb_tx + 
                snr_i1 * sqrt(S_i1.r*S_i1.r + S_i1.i*S_i1.i) +
                snr_i2 * sqrt(S_i2.r*S_i2.r + S_i2.i*S_i2.i)));
  }
  
  return (10 * log10(avg_sinr / (nb_rb * 2)));
}
```

**Equation:**

$$
\text{SINR}_{\text{avg}} = \frac{1}{2 \cdot N_{\text{RB}}} \sum_{f=0}^{2 N_{\text{RB}}-1} \frac{\gamma \cdot |H_f|^2}{N_{tx} + \gamma_{i1} |I_{1,f}| + \gamma_{i2} |I_{2,f}|}
$$

Where:
- $ \gamma = 10^{0.1 \cdot \text{SNR}_{\text{dB}}} $ (linear SNR)
- $ |H_f|^2 = \sum_{rx,tx} (H_{f,re}^2 + H_{f,im}^2) $ (channel power at subcarrier f)
- $ I_{1,f}, I_{2,f} $ = interference channel correlation terms

### 5.2 Per-Subcarrier SINR for CQI (LTE)

**File:** `openair1/PHY/LTE_UE_TRANSPORT/dci_tools_ue.c`

```c
double sinr_eff_cqi_calc(PHY_VARS_UE *ue, uint8_t eNB_id, uint8_t subframe)
{
  // Transmission Mode 1: Single antenna
  for (count = 0; count < frame_parms->N_RB_DL * 12; count++) {
    for (a_tx = 0; a_tx < frame_parms->nb_antenna_ports_eNB; a_tx++) {
      for (a_rx = 0; a_rx < frame_parms->nb_antennas_rx; a_rx++) {
        s_dB[count] = 10 * log10(
            pow(dl_channel_est[(a_tx<<1)+a_rx][2*count], 2) + 
            pow(dl_channel_est[(a_tx<<1)+a_rx][2*count+1], 2)
        ) - meas->n0_power_avg_dB;
      }
    }
  }
}
```

**Per-Subcarrier SINR:**

$$
\text{SINR}[k]_{\text{dB}} = 10 \cdot \log_{10}\left( |H_{\text{re}}[k]|^2 + |H_{\text{im}}[k]|^2 \right) - N_{0,\text{dB}}
$$

---

## 6. Effective SINR (EESM/MIESM)

For link-to-system mapping, OAI uses Effective SINR computation.

### 6.1 Exponential Effective SINR Mapping (EESM)

**File:** `openair1/SIMULATION/LTE_PHY/Abstraction/Training/sinr_Eff_Calc.m`

```matlab
% EESM Mapping
SINR_eff = 10 * log10(-1 * beta * log((1/p) * sum(exp((-10.^(SINR_p'./10)) ./ beta))));
```

**Equation:**

$$
\text{SINR}_{\text{eff}} = -\beta \cdot \ln\left( \frac{1}{N} \sum_{i=1}^{N} \exp\left( -\frac{\gamma_i}{\beta} \right) \right)
$$

Where:
- $ \gamma_i = 10^{\text{SINR}_i / 10} $ (linear SINR per subcarrier)
- $ \beta $ = modulation-dependent compression factor
- $ N $ = number of subcarriers

### 6.2 Mutual Information Effective SINR Mapping (MIESM)

```matlab
% MIESM Mapping
for t = 1:xize
    s = SINR_p(t,:);
    SI_p = interp1(newSNR, newC_siso_MQAM, s, 'linear', 'extrap');
    RBIR(t) = sum(SI_p / beta) / Pm;
end
SINR_eff = interp1(newRBIR, newSNR, RBIR, 'linear');
```

**Equation:**

$$
\text{RBIR} = \frac{1}{\beta \cdot P_m} \sum_{i=1}^{N} I(\gamma_i)
$$

$$
\text{SINR}_{\text{eff}} = I^{-1}(\text{RBIR})
$$

Where:
- $ I(\gamma) $ = mutual information function for the modulation scheme
- $ P_m $ = number of subcarriers in measurement
- $ \text{RBIR} $ = RB-level Information Rate

---

## 7. EdgeRIC/TinyTwin SNR Metrics

In the TinyTwin simulation environment, SNR metrics are exposed via protobuf:

**File:** `sims/siso/tti_experiments/edgeric-v2/protobufs/metrics.proto`

```protobuf
message UeMetrics {
    uint32 rnti = 1;
    uint32 cqi = 2;
    float snr = 3;       // PUSCH SNR in dB
    float tx_bytes = 4;
    float rx_bytes = 5;
    uint32 dl_buffer = 6;
    uint32 ul_buffer = 7;
    float dl_tbs = 8;
}
```

The SNR is derived from `pusch_snrx10`:

```c
ric_set_snr(agent, UE->rnti, sched_ctrl->pusch_snrx10 / 10);
```

---

## 8. Summary of Key Variables

| Variable | Location | Description | Unit |
|----------|----------|-------------|------|
| `ul_cqi` | PHY→MAC | Quantized UL channel quality | 0-255 (0.5dB steps, offset -64dB) |
| `pusch_snrx10` | MAC | PUSCH SNR × 10 | dB × 10 |
| `pucch_snrx10` | MAC | PUCCH SNR × 10 | dB × 10 |
| `wideband_cqi_tot` | PHY | Wideband CQI from channel estimates | dB |
| `n0_power_tot` | PHY | Total noise power estimate | Linear |
| `snr_per_rb` | PHY | Per-RB SNR from SRS | dB |

---

## 9. References

- 3GPP TS 38.214: NR Physical layer procedures for data
- 3GPP TS 36.213: LTE Physical layer procedures
- OAI Source: `openair1/PHY/NR_ESTIMATION/`
- OAI Source: `openair2/LAYER2/NR_MAC_gNB/`
- OAI Source: `openair1/SIMULATION/TOOLS/`
