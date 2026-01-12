# Channel-to-Control Decisions in OpenAirInterface

This document describes how channel conditions affect control decisions within the OAI stack:
- SINR computation
- CQI mapping  
- MCS selection

Each section identifies what follows **3GPP standards** vs **OAI design decisions**.

---

## 5G NR Complete Control Flow

```mermaid
flowchart TB
    subgraph CHANNEL["📡 PHYSICAL CHANNEL"]
        DL_CH[/"Downlink Channel<br/>(fading, pathloss, interference)"/]
        UL_CH[/"Uplink Channel<br/>(fading, pathloss, interference)"/]
    end

    subgraph UE_PHY["📱 UE PHY LAYER<br/>openair1/PHY/NR_UE_TRANSPORT/"]
        subgraph CSI_MEAS["CSI Measurement (csi_rx.c)"]
            CSIRS_RX["Receive CSI-RS<br/>nr_ue_csi_rs_procedures()"]
            CH_EST["Channel Estimation<br/>nr_csi_rs_channel_estimation()<br/>→ csi_rs_estimated_channel_freq"]
            RSRP["RSRP Measurement<br/>rsrp_sum += |rx_signal|²"]
            NOISE["Noise Estimation<br/>noise_power"]
        end
        
        subgraph SINR_CALC["SINR & PMI (csi_rx.c)"]
            PMI_EST["PMI Estimation<br/>nr_csi_rs_pmi_estimation()"]
            SINR_LOOP["For each precoder i2=0..3:<br/>tested_precoded_sinr[i2] =<br/>signal_power - interference_noise"]
            BEST_PMI["Select best PMI:<br/>i2 = argmax(sinr)"]
            SINR_DB["precoded_sinr_dB =<br/>dB_fixed(best_sinr)"]
        end
        
        subgraph CQI_MAP["CQI Mapping (csi_rx.c)"]
            CQI_EST["nr_csi_rs_cqi_estimation()"]
            CQI_TABLE["SINR→CQI Thresholds:<br/>≤0dB→CQI=0<br/>1-2dB→CQI=4<br/>3dB→CQI=5<br/>...<br/>>19dB→CQI=15"]
            CQI_OUT["CQI index (0-15)"]
        end
        
        subgraph RI_CALC["Rank Indicator"]
            RI_EST["nr_csi_rs_ri_estimation()<br/>rank_indicator = 0 or 1"]
        end
    end
    
    subgraph UE_MAC["📱 UE MAC LAYER"]
        CSI_REPORT["CSI Report Structure:<br/>• CRI (resource indicator)<br/>• RI (rank)<br/>• PMI (precoder)<br/>• CQI (quality)"]
        UCI_ENCODE["UCI Encoding<br/>→ PUCCH/PUSCH"]
    end
    
    subgraph AIR["📶 AIR INTERFACE"]
        PUCCH["PUCCH Format 2/3/4<br/>(periodic CSI)"]
        PUSCH["PUSCH<br/>(aperiodic CSI + data)"]
    end
    
    subgraph GNB_PHY["🗼 gNB PHY LAYER"]
        UCI_DEC["UCI Decoding<br/>Extract CQI bits"]
        UL_CQI["UL CQI Measurement<br/>ul_cqi (0-255)"]
    end
    
    subgraph GNB_MAC["🗼 gNB MAC SCHEDULER"]
        subgraph UCI_PROC["UCI Processing (gNB_scheduler_uci.c)"]
            EVAL_CQI["evaluate_cqi_report()<br/>• Extract 4-bit CQI<br/>• Store in sched_ctrl"]
            EVAL_RI["evaluate_ri_report()"]
            EVAL_PMI["evaluate_pmi_report()"]
        end
        
        subgraph CQI2MCS["CQI→MCS (gNB_scheduler_primitives.c)"]
            GET_MCS_CQI["get_mcs_from_cqi()<br/>1. Lookup cqi_table[cqi_idx]<br/>   → target_Qm, target_R<br/>2. Loop MCS 0→28:<br/>   if Qm==target && R≥target<br/>   → return MCS<br/>3. Default: MCS=9"]
            DL_MAX_MCS["sched_ctrl→dl_max_mcs<br/>(CQI-derived limit)"]
        end
        
        subgraph BLER_ADAPT["BLER Adaptation (gNB_scheduler_primitives.c)"]
            BLER_STATS["HARQ Statistics:<br/>• rounds[0] = TX count<br/>• rounds[1] = ReTX count"]
            BLER_CALC["get_mcs_from_bler()<br/>1. BLER = retx/total<br/>2. EMA filter (α=0.9)<br/>3. Every 10 frames:<br/>   BLER<lower → MCS++<br/>   BLER>upper → MCS--"]
            MCS_OUT["Adapted MCS (0-28)"]
        end
        
        subgraph DL_SCHED["DL Scheduler (gNB_scheduler_dlsch.c)"]
            PF_DL["pf_dl() - Proportional Fair"]
            DL_MCS_SEL["DL MCS Selection:<br/>if harq_round_max==1:<br/>  mcs = max_mcs<br/>else:<br/>  mcs = get_mcs_from_bler()"]
            DL_TBS["TBS Calculation:<br/>nr_compute_tbs(Qm, R, PRBs)"]
        end
        
        subgraph UL_SCHED["UL Scheduler (gNB_scheduler_ulsch.c)"]
            PUSCH_SNR["PUSCH SNR Calculation:<br/>pusch_snrx10 =<br/>ul_cqi×5 - 640 - txpower×10"]
            PF_UL["pf_ul() - Proportional Fair"]
            UL_MCS_SEL["UL MCS Selection:<br/>get_mcs_from_bler()"]
            UL_TBS["TBS Calculation"]
        end
    end
    
    subgraph OUTPUT["📊 SCHEDULING OUTPUT"]
        DCI["DCI (Downlink Control Info):<br/>• MCS index<br/>• RB allocation<br/>• HARQ process ID<br/>• NDI, RV"]
        PDSCH["PDSCH Transmission<br/>with selected MCS"]
        PUSCH_GRANT["PUSCH Grant<br/>with UL MCS"]
    end

    %% Flow connections
    DL_CH --> CSIRS_RX
    CSIRS_RX --> CH_EST
    CH_EST --> RSRP
    CH_EST --> NOISE
    RSRP --> PMI_EST
    NOISE --> PMI_EST
    CH_EST --> PMI_EST
    PMI_EST --> SINR_LOOP
    SINR_LOOP --> BEST_PMI
    BEST_PMI --> SINR_DB
    SINR_DB --> CQI_EST
    CQI_EST --> CQI_TABLE
    CQI_TABLE --> CQI_OUT
    CH_EST --> RI_EST
    
    CQI_OUT --> CSI_REPORT
    RI_EST --> CSI_REPORT
    BEST_PMI --> CSI_REPORT
    CSI_REPORT --> UCI_ENCODE
    UCI_ENCODE --> PUCCH
    UCI_ENCODE --> PUSCH
    
    PUCCH --> UCI_DEC
    PUSCH --> UCI_DEC
    UL_CH --> UL_CQI
    
    UCI_DEC --> EVAL_CQI
    EVAL_CQI --> EVAL_RI
    EVAL_RI --> EVAL_PMI
    
    EVAL_CQI --> GET_MCS_CQI
    GET_MCS_CQI --> DL_MAX_MCS
    
    DL_MAX_MCS --> PF_DL
    BLER_STATS --> BLER_CALC
    BLER_CALC --> MCS_OUT
    PF_DL --> DL_MCS_SEL
    MCS_OUT --> DL_MCS_SEL
    DL_MCS_SEL --> DL_TBS
    DL_TBS --> DCI
    DCI --> PDSCH
    
    UL_CQI --> PUSCH_SNR
    PUSCH_SNR --> PF_UL
    PF_UL --> UL_MCS_SEL
    BLER_CALC --> UL_MCS_SEL
    UL_MCS_SEL --> UL_TBS
    UL_TBS --> PUSCH_GRANT
    
    %% Styling
    classDef channel fill:#e1f5fe,stroke:#01579b
    classDef ue_phy fill:#f3e5f5,stroke:#4a148c
    classDef ue_mac fill:#fce4ec,stroke:#880e4f
    classDef air fill:#fff3e0,stroke:#e65100
    classDef gnb_phy fill:#e8f5e9,stroke:#1b5e20
    classDef gnb_mac fill:#e3f2fd,stroke:#0d47a1
    classDef output fill:#fff8e1,stroke:#ff6f00
    
    class DL_CH,UL_CH channel
    class CSIRS_RX,CH_EST,RSRP,NOISE,PMI_EST,SINR_LOOP,BEST_PMI,SINR_DB,CQI_EST,CQI_TABLE,CQI_OUT,RI_EST ue_phy
    class CSI_REPORT,UCI_ENCODE ue_mac
    class PUCCH,PUSCH air
    class UCI_DEC,UL_CQI gnb_phy
    class EVAL_CQI,EVAL_RI,EVAL_PMI,GET_MCS_CQI,DL_MAX_MCS,BLER_STATS,BLER_CALC,MCS_OUT,PF_DL,DL_MCS_SEL,DL_TBS,PUSCH_SNR,PF_UL,UL_MCS_SEL,UL_TBS gnb_mac
    class DCI,PDSCH,PUSCH_GRANT output
```

---

## 5G NR: Detailed DL vs UL Paths

```mermaid
flowchart LR
    subgraph DL_PATH["⬇️ DOWNLINK PATH"]
        direction TB
        DL1["1️⃣ gNB sends CSI-RS"]
        DL2["2️⃣ UE measures channel<br/>(csi_rx.c)"]
        DL3["3️⃣ UE computes SINR<br/>nr_csi_rs_pmi_estimation()"]
        DL4["4️⃣ UE maps SINR→CQI<br/>nr_csi_rs_cqi_estimation()"]
        DL5["5️⃣ UE sends CSI report<br/>(PUCCH/PUSCH)"]
        DL6["6️⃣ gNB parses CQI<br/>evaluate_cqi_report()"]
        DL7["7️⃣ gNB: CQI→max_mcs<br/>get_mcs_from_cqi()"]
        DL8["8️⃣ gNB: BLER adapt<br/>get_mcs_from_bler()"]
        DL9["9️⃣ gNB schedules PDSCH<br/>pf_dl()"]
        
        DL1 --> DL2 --> DL3 --> DL4 --> DL5 --> DL6 --> DL7 --> DL8 --> DL9
    end
    
    subgraph UL_PATH["⬆️ UPLINK PATH"]
        direction TB
        UL1["1️⃣ UE sends PUSCH"]
        UL2["2️⃣ gNB measures ul_cqi<br/>(PHY layer)"]
        UL3["3️⃣ gNB computes SNR<br/>pusch_snrx10 =<br/>ul_cqi×5 - 640"]
        UL4["4️⃣ gNB: BLER adapt<br/>get_mcs_from_bler()"]
        UL5["5️⃣ gNB schedules PUSCH<br/>pf_ul()"]
        UL6["6️⃣ gNB sends UL grant<br/>(DCI format 0_1)"]
        
        UL1 --> UL2 --> UL3 --> UL4 --> UL5 --> UL6
    end
    
    subgraph KEY["🔑 KEY DIFFERENCES"]
        K1["DL: UE measures, reports CQI"]
        K2["UL: gNB measures directly"]
        K3["DL: CQI sets max_mcs limit"]
        K4["UL: No CQI, pure BLER adapt"]
    end
```

---

## LTE Complete Control Flow

```mermaid
flowchart TB
    subgraph CHANNEL_LTE["📡 LTE PHYSICAL CHANNEL"]
        DL_CH_LTE[/"Downlink Channel<br/>(CRS-based measurement)"/]
        UL_CH_LTE[/"Uplink Channel"/]
    end

    subgraph UE_PHY_LTE["📱 UE PHY LAYER<br/>openair1/PHY/LTE_UE_TRANSPORT/"]
        subgraph CH_EST_LTE["Channel Estimation"]
            CRS_RX["Receive CRS<br/>(Cell-specific Reference Signal)"]
            DL_CH_EST["DL Channel Estimates<br/>dl_ch_estimates[eNB_id]"]
            NOISE_LTE["Noise Power<br/>n0_power_avg_dB"]
        end
        
        subgraph SINR_LTE["SINR Calculation (dci_tools_ue.c)"]
            SINR_EFF["sinr_eff_cqi_calc()"]
            TM_SWITCH["Switch on Transmission Mode:"]
            TM1["TM1 (SISO):<br/>s_dB = 10×log10(|H|²) - N0"]
            TM2["TM2 (Tx Diversity):<br/>s_dB = 10×log10(Σ|H|²/2) - N0"]
            TM5["TM5 (MU-MIMO):<br/>PMI-weighted combining"]
            TM6["TM6 (Closed-loop):<br/>Beamforming gain"]
            SINR_ARR["sinr_CQI_dB[subcarrier]"]
        end
        
        subgraph CQI_LTE["CQI Mapping (dci_tools_ue.c)"]
            SINR2CQI["sinr2cqi(sinr, trans_mode)"]
            CQI_THRESH["SINR Thresholds (OAI):<br/>≤-4.89dB → CQI 0<br/>-4.89 to -3.53 → CQI 3<br/>-3.53 to -1.93 → CQI 4<br/>...<br/>>17.5dB → CQI 15"]
            LA_MODE{"flag_LA?"}
            LA_TABLE["Per-TM lookup table:<br/>sinr_to_cqi[trans_mode][h]"]
            CQI_OUT_LTE["CQI index (0-15)"]
        end
        
        subgraph PMI_LTE["PMI Calculation"]
            QUANT_PMI["quantize_subband_pmi()"]
            PMI_OUT["PMI index"]
        end
        
        subgraph SUBBAND["Subband CQI"]
            SUBBAND_CQI["fill_subband_cqi()<br/>Differential CQI per subband"]
            WB_CQI["Wideband CQI"]
        end
    end
    
    subgraph UE_MAC_LTE["📱 UE MAC LAYER"]
        FILL_CQI["fill_CQI()<br/>Pack CQI/PMI into UCI"]
        UCI_FORMAT["UCI Format Selection:<br/>• HLC_subband_cqi_nopmi<br/>• HLC_subband_cqi_mcs_CBA<br/>• wideband_cqi_rank1_2A"]
        PUCCH_LTE["PUCCH Format 2/2a/2b"]
        PUSCH_LTE["PUSCH (with UCI)"]
    end
    
    subgraph AIR_LTE["📶 AIR INTERFACE"]
        UCI_TX["UCI Transmission<br/>(CQI + ACK/NACK)"]
    end
    
    subgraph ENB_PHY["🗼 eNB PHY LAYER"]
        UCI_RX["UCI Reception"]
        PUSCH_MEAS["PUSCH Measurements:<br/>• ul_cqi<br/>• timing_advance"]
    end
    
    subgraph ENB_MAC["🗼 eNB MAC SCHEDULER<br/>openair2/LAYER2/MAC/"]
        subgraph CQI_PROC_LTE["CQI Processing"]
            EXTRACT_CQI["Extract CQI from UCI<br/>UE_sched_ctrl→dl_cqi"]
            PUSCH_SNR_LTE["PUSCH SNR:<br/>pusch_snr = (ul_cqi×5 - 640)/10"]
        end
        
        subgraph SCHED_LTE["Scheduler (eNB_scheduler_*.c)"]
            DL_SCHED_LTE["DL Scheduler:<br/>• Round Robin<br/>• Proportional Fair<br/>• Max C/I"]
            UL_SCHED_LTE["UL Scheduler:<br/>eNB_scheduler_ulsch.c"]
        end
        
        subgraph MCS_LTE["MCS Selection"]
            MCS_TABLE_LTE["TBStable lookup<br/>TBStable[I_TBS][N_PRB-1]"]
            I_TBS_CALC["I_TBS = get_I_TBS_DL(mcs)"]
            TBS_OUT["Transport Block Size"]
        end
        
        subgraph TPC_LTE["Power Control"]
            TPC_CALC["TPC Command:<br/>Based on pusch_snr vs target"]
            TPC_OUT["TPC bits in DCI"]
        end
    end
    
    subgraph OUTPUT_LTE["📊 SCHEDULING OUTPUT"]
        DCI_LTE["DCI Format 1/1A/2/2A:<br/>• MCS (5 bits)<br/>• RB allocation<br/>• HARQ process<br/>• TPC"]
        PDSCH_LTE["PDSCH Transmission"]
        DCI0["DCI Format 0:<br/>• UL MCS<br/>• RB allocation<br/>• CQI request bit"]
    end

    %% Flow connections
    DL_CH_LTE --> CRS_RX
    CRS_RX --> DL_CH_EST
    CRS_RX --> NOISE_LTE
    DL_CH_EST --> SINR_EFF
    NOISE_LTE --> SINR_EFF
    SINR_EFF --> TM_SWITCH
    TM_SWITCH --> TM1
    TM_SWITCH --> TM2
    TM_SWITCH --> TM5
    TM_SWITCH --> TM6
    TM1 --> SINR_ARR
    TM2 --> SINR_ARR
    TM5 --> SINR_ARR
    TM6 --> SINR_ARR
    
    SINR_ARR --> SINR2CQI
    SINR2CQI --> LA_MODE
    LA_MODE -->|No| CQI_THRESH
    LA_MODE -->|Yes| LA_TABLE
    CQI_THRESH --> CQI_OUT_LTE
    LA_TABLE --> CQI_OUT_LTE
    
    DL_CH_EST --> QUANT_PMI
    QUANT_PMI --> PMI_OUT
    
    SINR_ARR --> SUBBAND_CQI
    SUBBAND_CQI --> WB_CQI
    
    CQI_OUT_LTE --> FILL_CQI
    PMI_OUT --> FILL_CQI
    WB_CQI --> FILL_CQI
    FILL_CQI --> UCI_FORMAT
    UCI_FORMAT --> PUCCH_LTE
    UCI_FORMAT --> PUSCH_LTE
    PUCCH_LTE --> UCI_TX
    PUSCH_LTE --> UCI_TX
    
    UCI_TX --> UCI_RX
    UL_CH_LTE --> PUSCH_MEAS
    
    UCI_RX --> EXTRACT_CQI
    PUSCH_MEAS --> PUSCH_SNR_LTE
    
    EXTRACT_CQI --> DL_SCHED_LTE
    DL_SCHED_LTE --> MCS_TABLE_LTE
    MCS_TABLE_LTE --> I_TBS_CALC
    I_TBS_CALC --> TBS_OUT
    TBS_OUT --> DCI_LTE
    DCI_LTE --> PDSCH_LTE
    
    PUSCH_SNR_LTE --> UL_SCHED_LTE
    PUSCH_SNR_LTE --> TPC_CALC
    UL_SCHED_LTE --> DCI0
    TPC_CALC --> TPC_OUT
    TPC_OUT --> DCI0
```

---

## LTE vs 5G NR: Side-by-Side Comparison

```mermaid
flowchart TB
    subgraph LTE_SIDE["📘 LTE (4G)"]
        direction TB
        
        subgraph LTE_REF["Reference Signals"]
            LTE_CRS["CRS<br/>(Cell-specific RS)<br/>Always-on, full bandwidth"]
        end
        
        subgraph LTE_MEAS["Measurements"]
            LTE_SINR_M["SINR per subcarrier<br/>sinr_eff_cqi_calc()"]
            LTE_WB["Wideband + Subband CQI"]
        end
        
        subgraph LTE_TM["Transmission Modes"]
            LTE_TM1["TM1: SISO"]
            LTE_TM2["TM2: Tx Diversity"]
            LTE_TM3["TM3: Open-loop SM"]
            LTE_TM4["TM4: Closed-loop SM"]
            LTE_TM5["TM5: MU-MIMO"]
            LTE_TM6["TM6: Closed-loop Rank1"]
            LTE_TM7["TM7-9: Beamforming"]
        end
        
        subgraph LTE_REPORT["CSI Reporting"]
            LTE_PUCCH_REP["PUCCH Format 2/2a/2b<br/>(4-11 bits)"]
            LTE_PUSCH_REP["PUSCH aperiodic<br/>(up to 64 bits)"]
        end
        
        subgraph LTE_SCHED["Scheduling"]
            LTE_DCI_F["DCI Formats:<br/>1, 1A, 1B, 1C, 1D, 2, 2A, 2B"]
            LTE_MCS_T["MCS 0-28<br/>(29-31 reserved)"]
            LTE_TBS_T["TBS Table:<br/>36.213 Table 7.1.7.2.1-1"]
        end
        
        subgraph LTE_FILES["📁 Key Files"]
            LTE_F1["dci_tools_ue.c<br/>sinr2cqi(), fill_CQI()"]
            LTE_F2["eNB_scheduler_dlsch.c"]
            LTE_F3["eNB_scheduler_ulsch.c"]
            LTE_F4["lte_ue_measurements.c"]
        end
    end
    
    subgraph NR_SIDE["📗 NR (5G)"]
        direction TB
        
        subgraph NR_REF["Reference Signals"]
            NR_CSIRS["CSI-RS<br/>(configurable, flexible)<br/>On-demand, variable BW"]
            NR_CSIIM["CSI-IM<br/>(Interference Measurement)"]
        end
        
        subgraph NR_MEAS["Measurements"]
            NR_SINR_M["Precoded SINR<br/>nr_csi_rs_pmi_estimation()"]
            NR_WB_NR["Wideband CQI<br/>(Subband optional)"]
        end
        
        subgraph NR_LAYER["Layers & Ports"]
            NR_RI["RI: 1-8 layers"]
            NR_PMI["PMI: Type I/II codebook"]
            NR_PORTS["Up to 32 antenna ports"]
        end
        
        subgraph NR_REPORT["CSI Reporting"]
            NR_PUCCH_REP["PUCCH Format 2/3/4<br/>(up to 1706 bits)"]
            NR_PUSCH_REP["PUSCH aperiodic<br/>(large payload)"]
            NR_MAC_CE["MAC-CE reporting"]
        end
        
        subgraph NR_SCHED["Scheduling"]
            NR_DCI_F["DCI Formats:<br/>1_0, 1_1, 0_0, 0_1"]
            NR_MCS_T["MCS Tables 1/2/3<br/>(0-28, up to 256QAM)"]
            NR_TBS_NR["TBS Formula:<br/>38.214 Section 5.1.3.2"]
        end
        
        subgraph NR_FILES["📁 Key Files"]
            NR_F1["csi_rx.c<br/>nr_csi_rs_*()"]
            NR_F2["gNB_scheduler_dlsch.c"]
            NR_F3["gNB_scheduler_ulsch.c"]
            NR_F4["gNB_scheduler_primitives.c"]
        end
    end
    
    LTE_REF ~~~ NR_REF
    LTE_MEAS ~~~ NR_MEAS
    LTE_TM ~~~ NR_LAYER
    LTE_REPORT ~~~ NR_REPORT
    LTE_SCHED ~~~ NR_SCHED
    LTE_FILES ~~~ NR_FILES
```

---

## Data Structures Flow

```mermaid
flowchart LR
    subgraph UE_STRUCTS["📱 UE Data Structures"]
        PHY_MEAS["PHY_MEASUREMENTS<br/>├─ wideband_cqi_avg[eNB]<br/>├─ subband_cqi_dB[eNB][ant][sb]<br/>├─ n0_power_avg_dB<br/>└─ precoded_sinr_dB"]
        
        CSI_INFO["nr_csi_info_t<br/>├─ csi_rs_generated_signal<br/>├─ csi_rs_received_signal<br/>├─ interference_plus_noise_power<br/>└─ csi_im_meas_computed"]
        
        CSIRS_MEAS["csirs_measurements<br/>├─ rsrp, rsrp_dBm<br/>├─ rank_indicator<br/>├─ i1[3], i2[1]<br/>└─ cqi"]
    end
    
    subgraph GNB_STRUCTS["🗼 gNB Data Structures"]
        UE_INFO["NR_UE_info_t<br/>├─ rnti<br/>├─ current_DL_BWP<br/>├─ current_UL_BWP<br/>├─ UE_sched_ctrl<br/>└─ mac_stats"]
        
        SCHED_CTRL["NR_UE_sched_ctrl_t<br/>├─ CSI_report<br/>│  └─ cri_ri_li_pmi_cqi_report<br/>│     ├─ wb_cqi_1tb<br/>│     ├─ ri, pmi_x1, pmi_x2<br/>│     └─ cqi_table<br/>├─ dl_max_mcs<br/>├─ dl_bler_stats<br/>├─ ul_bler_stats<br/>├─ pusch_snrx10<br/>└─ sched_pdsch/pusch"]
        
        BLER_STATS["NR_bler_stats_t<br/>├─ last_frame<br/>├─ mcs<br/>├─ bler<br/>└─ rounds[8]"]
        
        BLER_OPT["NR_bler_options_t<br/>├─ upper (target max)<br/>├─ lower (target min)<br/>├─ max_mcs<br/>└─ harq_round_max"]
    end
    
    subgraph FLOW_ARROWS["Data Flow"]
        PHY_MEAS -->|"sinr_eff"| CSIRS_MEAS
        CSI_INFO -->|"measurements"| CSIRS_MEAS
        CSIRS_MEAS -->|"CSI report"| SCHED_CTRL
        SCHED_CTRL -->|"tracks"| BLER_STATS
        BLER_OPT -->|"configures"| BLER_STATS
        SCHED_CTRL -->|"part of"| UE_INFO
    end
```

---

## HARQ Feedback Loop for MCS Adaptation

```mermaid
sequenceDiagram
    participant gNB_TX as gNB TX<br/>(PDSCH)
    participant UE as UE
    participant gNB_RX as gNB RX<br/>(PUCCH)
    participant SCHED as gNB Scheduler<br/>(get_mcs_from_bler)
    
    Note over gNB_TX,SCHED: Frame N: Initial Transmission
    gNB_TX->>UE: PDSCH (MCS=15, TBS=2000)
    UE->>UE: Decode attempt
    
    alt Decode Success
        UE->>gNB_RX: HARQ-ACK
        gNB_RX->>SCHED: rounds[0]++ (success)
        SCHED->>SCHED: BLER = retx/total<br/>BLER low → consider MCS++
    else Decode Failure
        UE->>gNB_RX: HARQ-NACK
        gNB_RX->>SCHED: rounds[0]++, rounds[1]++ (retx needed)
        SCHED->>SCHED: BLER = retx/total<br/>BLER high → MCS--
    end
    
    Note over gNB_TX,SCHED: Frame N+10: BLER Update
    SCHED->>SCHED: if (frame - last_frame >= 10):<br/>  update_mcs()
    
    Note over SCHED: BLER Thresholds (OAI defaults):<br/>lower=0.01 (1%)<br/>upper=0.10 (10%)
    
    alt BLER < 1%
        SCHED->>gNB_TX: MCS++ (16)
    else BLER > 10%
        SCHED->>gNB_TX: MCS-- (14)
    else 1% ≤ BLER ≤ 10%
        SCHED->>gNB_TX: Keep MCS (15)
    end
```

---

## Complete Function Call Graph

```mermaid
flowchart TB
    subgraph UE_CALL["📱 UE Side Call Graph"]
        direction TB
        UE_ENTRY["phy_procedures_UE_RX()"]
        UE_CSI["nr_ue_csi_rs_procedures()"]
        UE_CH["nr_csi_rs_channel_estimation()"]
        UE_RSRP["nr_get_csi_rs_signal()"]
        UE_RI["nr_csi_rs_ri_estimation()"]
        UE_PMI["nr_csi_rs_pmi_estimation()"]
        UE_CQI["nr_csi_rs_cqi_estimation()"]
        UE_FILL["nr_fill_dl_indication()"]
        
        UE_ENTRY --> UE_CSI
        UE_CSI --> UE_CH
        UE_CSI --> UE_RSRP
        UE_CH --> UE_RI
        UE_CH --> UE_PMI
        UE_PMI --> UE_CQI
        UE_CQI --> UE_FILL
    end
    
    subgraph GNB_CALL["🗼 gNB Side Call Graph"]
        direction TB
        GNB_ENTRY["gNB_dlsch_ulsch_scheduler()"]
        GNB_UCI["nr_schedule_pucch()<br/>nr_rx_pucch()"]
        GNB_EVAL["extract_pucch_csi()"]
        GNB_CQI_E["evaluate_cqi_report()"]
        GNB_CQI2MCS["get_mcs_from_cqi()"]
        GNB_DL["nr_schedule_dlsch()<br/>→ pf_dl()"]
        GNB_BLER["get_mcs_from_bler()"]
        GNB_TBS["nr_compute_tbs()"]
        GNB_FILL["fill_pdcch_pdu()<br/>fill_pdsch_pdu()"]
        
        GNB_ENTRY --> GNB_UCI
        GNB_UCI --> GNB_EVAL
        GNB_EVAL --> GNB_CQI_E
        GNB_CQI_E --> GNB_CQI2MCS
        GNB_CQI2MCS --> GNB_DL
        GNB_DL --> GNB_BLER
        GNB_BLER --> GNB_TBS
        GNB_TBS --> GNB_FILL
        
        GNB_UL_ENTRY["handle_nr_ul_harq()"]
        GNB_SNR["pusch_snrx10 calculation"]
        GNB_UL["nr_schedule_ulsch()<br/>→ pf_ul()"]
        GNB_UL_BLER["get_mcs_from_bler() (UL)"]
        
        GNB_UL_ENTRY --> GNB_SNR
        GNB_SNR --> GNB_UL
        GNB_UL --> GNB_UL_BLER
    end
```

---

## 1. SINR Computation

### 1.1 NR/5G: CSI-RS Based SINR at UE

📁 **File:** `openair1/PHY/NR_UE_TRANSPORT/csi_rx.c`  
📍 **Function:** `nr_csi_rs_pmi_estimation()` (line ~580)

**Call Chain:**
```
nr_ue_csi_rs_procedures()           # Entry point
  └── nr_csi_rs_channel_estimation()  # Get channel estimates
  └── nr_csi_rs_pmi_estimation()      # Calculate SINR + PMI
        └── nr_csi_rs_cqi_estimation()  # Map SINR → CQI
```

**Code Snippet:**
```c
// File: openair1/PHY/NR_UE_TRANSPORT/csi_rx.c
// Function: nr_csi_rs_pmi_estimation() around line 670

// For each tested precoder, calculate signal power vs interference+noise
for(int tested_i2 = 0; tested_i2 < 4; tested_i2++) {
    // ... precoding matrix applied ...
    
    // SINR = signal power - interference+noise (in log domain for dB)
    tested_precoded_sinr[tested_i2] = (int32_t)precoded_signal_power - 
                                       (int32_t)interference_plus_noise_power;
}

// Select best precoder (highest SINR)
if(rank_indicator == 0) {
    for(int tested_i2 = 0; tested_i2 < 4; tested_i2++) {
        if(tested_precoded_sinr[tested_i2] > tested_precoded_sinr[i2[0]]) {
            i2[0] = tested_i2;
        }
    }
    *precoded_sinr_dB = dB_fixed(tested_precoded_sinr[i2[0]]);
}
```

| Aspect | Standard/Decision |
|--------|-------------------|
| CSI-RS measurement procedure | **3GPP TS 38.214** Section 5.2.2 |
| SINR = signal/interference formula | **3GPP standard** physical layer definition |
| Precoder selection algorithm | **OAI design** - simple max SINR selection |

---

### 1.2 PUSCH SNR at gNB

📁 **File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c`  
📍 **Function:** `handle_nr_ul_harq()` (line ~749)

**Code Snippet:**
```c
// File: openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c
// Line ~752

// ul_cqi comes from PHY layer (0-255 scale)
// Convert to SNR in dB (×10 for fixed-point precision)
// Formula: SNR = (ul_cqi × 5 - 640) / 10  → gives SNR in dB
// The -640 offset and ×5 scaling are calibration factors

UE_scheduling_control->pusch_snrx10 = ul_cqi * 5 - 640 - (txpower_calc * 10);

// Example: ul_cqi = 150 → SNR = (150*5 - 640)/10 = 11.0 dB
```

| Aspect | Standard/Decision |
|--------|-------------------|
| UL CQI reporting from PHY | **FAPI interface** (nFAPI specification) |
| `ul_cqi * 5 - 640` formula | **OAI design** - empirical calibration |
| TX power compensation | **OAI design** - closed-loop power control adjustment |

---

### 1.3 LTE SINR (Simulation Abstraction)

📁 **File:** `openair1/SIMULATION/TOOLS/abstraction.c`  
📍 **Function:** `compute_sinr()` (line ~197)

```c
// File: openair1/SIMULATION/TOOLS/abstraction.c  
// Function: compute_sinr()

double compute_sinr(channel_desc_t *desc,
                    channel_desc_t *desc_i1,    // interferer 1
                    channel_desc_t *desc_i2,    // interferer 2
                    double snr_dB, double snr_i1_dB, double snr_i2_dB,
                    uint16_t nb_rb) 
{
    double avg_sinr = 0.0;
    
    // Loop over subcarriers (2 per RB)
    for (f = 0; f < 2*nb_rb; f++) {
        S = 0.0;  // Signal power
        
        // Sum channel power across TX/RX antennas
        for (aarx = 0; aarx < desc->nb_rx; aarx++) {
            for (aatx = 0; aatx < desc->nb_tx; aatx++) {
                // |H|² = real² + imag²
                S += (desc->chF[aarx+(aatx*desc->nb_rx)][f].r * 
                      desc->chF[aarx+(aatx*desc->nb_rx)][f].r +
                      desc->chF[aarx+(aatx*desc->nb_rx)][f].i * 
                      desc->chF[aarx+(aatx*desc->nb_rx)][f].i);
            }
        }
        
        // SINR = SNR × S / (noise + interference)
        avg_sinr += (snr * S / (desc->nb_tx + snr_i1*|H_i1| + snr_i2*|H_i2|));
    }
    
    return (10 * log10(avg_sinr / (2*nb_rb)));  // Average SINR in dB
}
```

| Aspect | Standard/Decision |
|--------|-------------------|
| SINR formula | **3GPP standard** - S/(I+N) |
| Per-subcarrier averaging | **OAI design** - EESM-like abstraction |

---

## 2. CQI Mapping

### 2.1 NR/5G: SINR → CQI at UE

📁 **File:** `openair1/PHY/NR_UE_TRANSPORT/csi_rx.c`  
📍 **Function:** `nr_csi_rs_cqi_estimation()` (line ~694)

```c
// File: openair1/PHY/NR_UE_TRANSPORT/csi_rx.c
// Function: nr_csi_rs_cqi_estimation()

int nr_csi_rs_cqi_estimation(const uint32_t precoded_sinr, uint8_t *cqi) 
{
    *cqi = 0;

    // OAI's SINR→CQI mapping table for AWGN channel, 10% BLER target
    // These thresholds are OAI's calibration, NOT from 3GPP spec
    
    if(precoded_sinr > 0 && precoded_sinr <= 2) {
        *cqi = 4;
    } else if(precoded_sinr == 3) {
        *cqi = 5;
    } else if(precoded_sinr > 3 && precoded_sinr <= 5) {
        *cqi = 6;
    } else if(precoded_sinr > 5 && precoded_sinr <= 7) {
        *cqi = 7;
    } else if(precoded_sinr > 7 && precoded_sinr <= 9) {
        *cqi = 8;
    } else if(precoded_sinr == 10) {
        *cqi = 9;
    } else if(precoded_sinr > 10 && precoded_sinr <= 12) {
        *cqi = 10;
    } else if(precoded_sinr > 12 && precoded_sinr <= 15) {
        *cqi = 11;
    } else if(precoded_sinr == 16) {
        *cqi = 12;
    } else if(precoded_sinr > 16 && precoded_sinr <= 18) {
        *cqi = 13;
    } else if(precoded_sinr == 19) {
        *cqi = 14;
    } else if(precoded_sinr > 19) {
        *cqi = 15;
    }
    return 0;
}
```

| Aspect | Standard/Decision |
|--------|-------------------|
| CQI index range 0-15 | **3GPP TS 38.214** Table 5.2.2.1-2 |
| SINR threshold values | **OAI design** - calibrated for AWGN, 10% BLER |
| SISO assumption | **OAI design** - simplified, comment says "Default SINR table for SISO scenario" |

> ⚠️ **Note:** 3GPP does NOT define SINR→CQI mapping. It only defines CQI→(modulation, code rate). The UE vendor decides how to map measured SINR to CQI.

---

### 2.2 LTE: SINR → CQI

📁 **File:** `openair1/PHY/LTE_UE_TRANSPORT/dci_tools_ue.c`  
📍 **Function:** `sinr2cqi()` (line ~2980)

```c
// File: openair1/PHY/LTE_UE_TRANSPORT/dci_tools_ue.c
// Function: sinr2cqi()

uint8_t sinr2cqi(double sinr, uint8_t trans_mode)
{
    uint8_t retValue = 0;

    if(flag_LA == 0) {
        // Ideal Channel Estimation thresholds (OAI calibrated)
        if (sinr <= -4.89)
            retValue = 0;
        else if (sinr < -3.53)
            retValue = 3;
        else if (sinr <= -1.93)
            retValue = 4;
        else if (sinr <= -0.43)
            retValue = 5;
        else if (sinr <= 1.11)
            retValue = 6;
        else if (sinr <= 3.26)
            retValue = 7;
        else if (sinr <= 5.0)
            retValue = 8;
        else if (sinr <= 7.0)
            retValue = 9;
        else if (sinr <= 9.0)
            retValue = 10;
        else if (sinr <= 11.0)
            retValue = 11;
        else if (sinr <= 13.0)
            retValue = 12;
        else if (sinr <= 15.5)
            retValue = 13;
        else if (sinr <= 17.5)
            retValue = 14;
        else
            retValue = 15;
    } else {
        // Link Adaptation mode: use per-transmission-mode table
        // sinr_to_cqi[trans_mode][cqi] lookup
        for(h = 0; h < 16; h++) {
            if(sinr <= sinr_to_cqi[trans_mode_tmp][h])
                retValue = h;
        }
    }
    
    LOG_D(PHY, "sinr=%f trans_mode=%d cqi=%d\n", sinr, trans_mode, retValue);
    return retValue;
}
```

| Aspect | Standard/Decision |
|--------|-------------------|
| CQI values 0-15 | **3GPP TS 36.213** Section 7.2.3 |
| SINR thresholds | **OAI design** - empirically derived |
| Per-TM adjustments | **OAI design** - accounts for MIMO gains |

---

### 2.3 CQI Tables at gNB

📁 **File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c`  
📍 **Lines:** 72-123

```c
// File: openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c

// 3GPP 38.214 Table 5.2.2.1-2 (CQI Table 1)
// Format: {Qm (modulation order), Code Rate × 1024}
static const uint16_t cqi_table1[16][2] = {
    {0, 0},      // CQI 0: out of range
    {2, 780},    // CQI 1: QPSK, R=78/1024
    {2, 1200},   // CQI 2: QPSK, R=120/1024
    {2, 1930},   // CQI 3: QPSK, R=193/1024
    {2, 3080},   // CQI 4: QPSK, R=308/1024
    {2, 4490},   // CQI 5: QPSK, R=449/1024
    {2, 6020},   // CQI 6: QPSK, R=602/1024
    {4, 3780},   // CQI 7: 16QAM, R=378/1024
    {4, 4900},   // CQI 8: 16QAM, R=490/1024
    {4, 6160},   // CQI 9: 16QAM, R=616/1024
    {6, 4660},   // CQI 10: 64QAM, R=466/1024
    {6, 5670},   // CQI 11: 64QAM, R=567/1024
    {6, 6660},   // CQI 12: 64QAM, R=666/1024
    {6, 7720},   // CQI 13: 64QAM, R=772/1024
    {6, 8730},   // CQI 14: 64QAM, R=873/1024
    {6, 9480}    // CQI 15: 64QAM, R=948/1024
};

// 3GPP 38.214 Table 5.2.2.1-3 (CQI Table 2 - 256QAM)
static const uint16_t cqi_table2[16][2] = {
    {0, 0},      // CQI 0
    {2, 780},    // CQI 1: QPSK
    // ... up to ...
    {8, 9480}    // CQI 15: 256QAM, R=948/1024
};

// 3GPP 38.214 Table 5.2.2.1-4 (CQI Table 3 - Low SE)
static const uint16_t cqi_table3[16][2] = {
    {0, 0},      // CQI 0
    {2, 300},    // CQI 1: QPSK, very low rate
    // ...
};
```

| Aspect | Standard/Decision |
|--------|-------------------|
| CQI Table 1 values | **3GPP TS 38.214** Table 5.2.2.1-2 (exact copy) |
| CQI Table 2 values | **3GPP TS 38.214** Table 5.2.2.1-3 (exact copy) |
| CQI Table 3 values | **3GPP TS 38.214** Table 5.2.2.1-4 (exact copy) |
| ×10 scaling (780 not 78) | **OAI design** - avoid floating point |

---

## 3. MCS Selection

### 3.1 CQI → MCS Mapping

📁 **File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c`  
📍 **Function:** `get_mcs_from_cqi()` (line ~242)

```c
// File: openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c
// Function: get_mcs_from_cqi()

uint8_t get_mcs_from_cqi(int mcs_table, int cqi_table, int cqi_idx)
{
    // Invalid CQI → default to MCS 9
    if (cqi_idx <= 0) {
        LOG_E(NR_MAC, "invalid cqi_idx %d, default to MCS 9\n", cqi_idx);
        return 9;
    }

    // Get target Qm and code rate from CQI table
    uint16_t target_qm, target_coderate;
    switch (cqi_table) {
        case 0:
            target_qm = cqi_table1[cqi_idx][0];
            target_coderate = cqi_table1[cqi_idx][1];
            break;
        case 1:
            target_qm = cqi_table2[cqi_idx][0];
            target_coderate = cqi_table2[cqi_idx][1];
            break;
        case 2:
            target_qm = cqi_table3[cqi_idx][0];
            target_coderate = cqi_table3[cqi_idx][1];
            break;
    }

    // Find MCS with same Qm and code rate >= target
    const int max_mcs = mcs_table == 1 ? 27 : 28;
    for (int i = 0; i <= max_mcs; i++) {
        const int R = nr_get_code_rate_dl(i, mcs_table);   // from 38.214 MCS table
        const int Qm = nr_get_Qm_dl(i, mcs_table);         // modulation order
        
        if (Qm == target_qm && target_coderate <= R)
            return i;
    }

    LOG_E(NR_MAC, "could not find MCS from cqi_idx %d, default to 9\n", cqi_idx);
    return 9;  // OAI default fallback
}
```

**Where it's called:**

📁 **File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_uci.c`  
📍 **Function:** `evaluate_cqi_report()` (line ~781)

```c
// File: openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_uci.c

static void evaluate_cqi_report(uint8_t *payload, ..., NR_UE_info_t *UE, uint8_t cqi_Table)
{
    NR_UE_sched_ctrl_t *sched_ctrl = &UE->UE_sched_ctrl;
    
    // Extract 4-bit CQI from UCI payload
    uint8_t temp_cqi = pickandreverse_bits(payload, 4, cumul_bits);
    
    // Store CQI report
    sched_ctrl->CSI_report.cri_ri_li_pmi_cqi_report.cqi_table = cqi_Table;
    sched_ctrl->CSI_report.cri_ri_li_pmi_cqi_report.wb_cqi_1tb = temp_cqi;
    
    // Convert CQI to max allowed MCS
    const int cqi_idx = sched_ctrl->CSI_report.cri_ri_li_pmi_cqi_report.wb_cqi_1tb;
    const int mcs_table = UE->current_DL_BWP.mcsTableIdx;
    sched_ctrl->dl_max_mcs = get_mcs_from_cqi(mcs_table, cqi_Table, cqi_idx);
}
```

| Aspect | Standard/Decision |
|--------|-------------------|
| MCS tables (Qm, R per MCS) | **3GPP TS 38.214** Tables 5.1.3.1-1/2/3 |
| CQI→MCS matching algorithm | **OAI design** - find first MCS with Qm match & R >= target |
| Default MCS = 9 fallback | **OAI design** - safe middle value |

---

### 3.2 BLER-based MCS Adaptation

📁 **File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c`  
📍 **Function:** `get_mcs_from_bler()` (line ~828)

```c
// File: openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c

#define BLER_UPDATE_FRAME 10   // OAI: update every 10 frames (100ms)
#define BLER_FILTER 0.9f       // OAI: exponential smoothing factor

int get_mcs_from_bler(const NR_bler_options_t *bler_options,
                      const NR_mac_dir_stats_t *stats,
                      NR_bler_stats_t *bler_stats,
                      int max_mcs,
                      frame_t frame)
{
    // First call: initialize to default MCS=9, BLER=midpoint
    if (bler_stats->last_frame == 0 && bler_stats->mcs == 0) {
        bler_stats->last_frame = frame;
        bler_stats->mcs = 9;
        bler_stats->bler = (bler_options->lower + bler_options->upper) / 2.0f;
    }
    
    // Check if enough time has passed (10 frames)
    int diff = frame - bler_stats->last_frame;
    if (diff < 0) diff += 1024;  // handle wrap-around
    if (diff < BLER_UPDATE_FRAME)
        return min(bler_stats->mcs, max_mcs);  // no update yet
    
    // Calculate BLER from HARQ statistics
    // rounds[0] = initial transmissions, rounds[1] = first retransmissions
    const int num_dl_sched = (int)(stats->rounds[0] - bler_stats->rounds[0]);
    const int num_dl_retx = (int)(stats->rounds[1] - bler_stats->rounds[1]);
    
    // BLER = retransmissions / total transmissions
    const float bler_window = num_dl_sched > 0 ? 
                              (float)num_dl_retx / num_dl_sched : 
                              bler_stats->bler;
    
    // Exponential moving average: new_bler = 0.9 * old + 0.1 * measured
    bler_stats->bler = BLER_FILTER * bler_stats->bler + 
                       (1 - BLER_FILTER) * bler_window;
    
    // MCS adaptation logic
    int new_mcs = min(bler_stats->mcs, max_mcs);
    
    if (bler_stats->bler < bler_options->lower && new_mcs < max_mcs && num_dl_sched > 3)
        new_mcs += 1;  // BLER too low → increase MCS
    else if ((bler_stats->bler > bler_options->upper && new_mcs > 6) ||
             (num_dl_sched <= 3 && new_mcs > 9))
        new_mcs -= 1;  // BLER too high → decrease MCS
    
    // Save state
    bler_stats->last_frame = frame;
    bler_stats->mcs = new_mcs;
    memcpy(bler_stats->rounds, stats->rounds, sizeof(stats->rounds));
    
    return new_mcs;
}
```

| Aspect | Standard/Decision |
|--------|-------------------|
| BLER = retx/total formula | **Standard concept** (BLER definition) |
| HARQ-based BLER estimation | **OAI design** - use HARQ ACK/NACK as proxy |
| Update every 10 frames | **OAI design** - tunable, balances responsiveness vs stability |
| EMA filter α=0.9 | **OAI design** - smoothing parameter |
| Target BLER thresholds | **OAI config** - `bler_options->lower/upper` |
| MCS±1 step adjustment | **OAI design** - conservative adaptation |
| Min MCS=6, fallback=9 | **OAI design** - safety bounds |

---

### 3.3 Scheduler Integration

📁 **File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_dlsch.c`  
📍 **Function:** Inside `pf_dl()` loop (line ~1092)

```c
// File: openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_dlsch.c
// Inside pf_dl() scheduling loop

const NR_bler_options_t *bo = &mac->dl_bler;
const int max_mcs_table = current_BWP->mcsTableIdx == 1 ? 27 : 28;
const int max_mcs = min(sched_ctrl->dl_max_mcs, max_mcs_table);  // CQI-derived limit

if (bo->harq_round_max == 1) {
    // No retransmissions allowed → use max MCS (aggressive)
    sched_pdsch->mcs = max_mcs;
} else {
    // BLER-based adaptation (conservative)
    sched_pdsch->mcs = get_mcs_from_bler(bo, stats, &sched_ctrl->dl_bler_stats, max_mcs, frame);
}
```

📁 **File:** `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c`  
📍 **Function:** Inside `pf_ul()` loop (line ~1906)

```c
// File: openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c
// Inside pf_ul() scheduling loop

const NR_bler_options_t *bo = &nrmac->ul_bler;
const int max_mcs_table = (current_BWP->mcs_table == 0 || current_BWP->mcs_table == 2) ? 28 : 27;
const int max_mcs = min(bo->max_mcs, max_mcs_table);

if (bo->harq_round_max == 1) {
    sched_pusch->mcs = max_mcs;
    sched_ctrl->ul_bler_stats.mcs = sched_pusch->mcs;
} else {
    sched_pusch->mcs = get_mcs_from_bler(bo, stats, &sched_ctrl->ul_bler_stats, max_mcs, frame);
}
```

| Aspect | Standard/Decision |
|--------|-------------------|
| Separate DL/UL MCS selection | **3GPP** - independent DL/UL link adaptation |
| `harq_round_max=1` → max MCS | **OAI design** - disable adaptation for testing |
| CQI sets upper bound on MCS | **OAI design** - CQI limits, BLER fine-tunes |

---

## 4. End-to-End Flow

```mermaid
sequenceDiagram
    participant UE_PHY as UE PHY<br/>csi_rx.c
    participant UE_MAC as UE MAC
    participant gNB_PHY as gNB PHY
    participant gNB_UCI as gNB UCI<br/>gNB_scheduler_uci.c
    participant gNB_SCHED as gNB Scheduler<br/>gNB_scheduler_dlsch.c
    
    Note over UE_PHY: CSI-RS received
    UE_PHY->>UE_PHY: nr_csi_rs_pmi_estimation()<br/>Calculate SINR
    UE_PHY->>UE_PHY: nr_csi_rs_cqi_estimation()<br/>SINR → CQI
    UE_PHY->>UE_MAC: CSI report (CQI, RI, PMI)
    UE_MAC->>gNB_PHY: PUCCH/PUSCH with UCI
    gNB_PHY->>gNB_UCI: CQI bits
    gNB_UCI->>gNB_UCI: evaluate_cqi_report()<br/>Parse CQI
    gNB_UCI->>gNB_UCI: get_mcs_from_cqi()<br/>CQI → max_mcs
    gNB_UCI->>gNB_SCHED: dl_max_mcs stored
    gNB_SCHED->>gNB_SCHED: get_mcs_from_bler()<br/>BLER adaptation
    Note over gNB_SCHED: Final MCS = min(BLER_mcs, CQI_max_mcs)
```

---

## 5. Files & Functions Quick Reference

| Step | File | Function | Line |
|------|------|----------|------|
| **NR SINR calc** | `openair1/PHY/NR_UE_TRANSPORT/csi_rx.c` | `nr_csi_rs_pmi_estimation()` | ~580 |
| **NR SINR→CQI** | `openair1/PHY/NR_UE_TRANSPORT/csi_rx.c` | `nr_csi_rs_cqi_estimation()` | ~694 |
| **LTE SINR→CQI** | `openair1/PHY/LTE_UE_TRANSPORT/dci_tools_ue.c` | `sinr2cqi()` | ~2980 |
| **CQI tables** | `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c` | `cqi_table1/2/3` | 72-123 |
| **CQI→MCS** | `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c` | `get_mcs_from_cqi()` | ~242 |
| **BLER→MCS** | `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c` | `get_mcs_from_bler()` | ~828 |
| **Parse CQI report** | `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_uci.c` | `evaluate_cqi_report()` | ~781 |
| **DL MCS selection** | `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_dlsch.c` | in `pf_dl()` | ~1092 |
| **UL MCS selection** | `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c` | in `pf_ul()` | ~1906 |
| **PUSCH SNR calc** | `openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c` | in `handle_nr_ul_harq()` | ~749 |

---

## 6. Summary: 3GPP vs OAI Design Decisions

| Component | 3GPP Standard | OAI Design Decision |
|-----------|---------------|---------------------|
| **CQI index range** | 0-15 (TS 38.214) | ✓ Follows standard |
| **CQI tables (Qm, R)** | Tables 5.2.2.1-2/3/4 | ✓ Exact copy |
| **MCS tables (Qm, R)** | Tables 5.1.3.1-1/2/3 | ✓ Exact copy |
| **SINR→CQI mapping** | Not specified | OAI defines thresholds |
| **CQI→MCS algorithm** | Not specified | OAI: match Qm, find R≥target |
| **BLER estimation** | Not specified | OAI: HARQ retx / total |
| **MCS adaptation rate** | Not specified | OAI: every 10 frames |
| **MCS step size** | Not specified | OAI: ±1 per update |
| **Default/fallback MCS** | Not specified | OAI: MCS 9 |
| **PUSCH SNR formula** | Not specified | OAI: `ul_cqi*5 - 640` |

---

## 7. Diagram Legend & Key Insights

### Color Coding in Diagrams

| Color | Meaning |
|-------|---------|
| 🔵 Blue | gNB/eNB MAC layer components |
| 🟣 Purple | UE PHY layer components |
| 🟢 Green | gNB/eNB PHY layer components |
| 🟡 Yellow/Orange | Air interface / Scheduling output |
| 🔷 Light Blue | Physical channel |

### Key Control Loops

```mermaid
flowchart LR
    subgraph OUTER["Outer Loop: CQI-based (slow)"]
        CQI_L["UE measures channel<br/>~10-40ms periodicity"]
        MAX_MCS["Sets dl_max_mcs ceiling"]
    end
    
    subgraph INNER["Inner Loop: BLER-based (fast)"]
        BLER_L["HARQ ACK/NACK feedback<br/>~1-4ms per HARQ"]
        ADAPT["Adapts MCS within ceiling<br/>Every 10 frames (~100ms)"]
    end
    
    CQI_L --> MAX_MCS --> INNER
    BLER_L --> ADAPT
```

### Critical Path for Latency

```mermaid
flowchart LR
    T0["T+0ms<br/>CSI-RS TX"] --> T1["T+1ms<br/>UE measures"] --> T2["T+4ms<br/>CSI report TX"] --> T3["T+5ms<br/>gNB decodes"] --> T4["T+6ms<br/>MCS decision"] --> T5["T+7ms<br/>PDSCH with new MCS"]
    
    style T0 fill:#e3f2fd
    style T5 fill:#c8e6c9
```

### Tuning Points (OAI Configurable)

| Parameter | Location | Default | Effect |
|-----------|----------|---------|--------|
| `BLER_UPDATE_FRAME` | gNB_scheduler_primitives.c | 10 | How often MCS adapts |
| `BLER_FILTER` | gNB_scheduler_primitives.c | 0.9 | Smoothing (higher = slower) |
| `bler_options.lower` | Config | 0.01 | Below this → MCS++ |
| `bler_options.upper` | Config | 0.10 | Above this → MCS-- |
| `harq_round_max` | Config | 4 | 1 = disable BLER adapt |
| SINR→CQI thresholds | csi_rx.c | Hardcoded | UE CQI mapping |

---

## 8. Quick Navigation

### To Modify SINR→CQI Mapping (UE side):
```
📁 openair1/PHY/NR_UE_TRANSPORT/csi_rx.c
📍 Function: nr_csi_rs_cqi_estimation() @ line ~694
```

### To Modify CQI→MCS Mapping (gNB side):
```
📁 openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c
📍 Function: get_mcs_from_cqi() @ line ~242
📍 Tables: cqi_table1/2/3 @ lines 72-123
```

### To Modify BLER Adaptation Logic:
```
📁 openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_primitives.c
📍 Function: get_mcs_from_bler() @ line ~828
📍 Constants: BLER_UPDATE_FRAME, BLER_FILTER @ line ~826
```

### To Modify UL SNR Calculation:
```
📁 openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c
📍 Line ~752: pusch_snrx10 = ul_cqi * 5 - 640 - (txpower_calc * 10)
```

### To Trace DL Scheduling:
```
📁 openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_dlsch.c
📍 Function: pf_dl() - proportional fair scheduler
📍 MCS selection @ line ~1092
```

### To Trace UL Scheduling:
```
📁 openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c
📍 Function: pf_ul() - proportional fair scheduler
📍 MCS selection @ line ~1906
```
