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

