%% ========================================================================
%  PROYECTO FINAL: Medición Diferencial Dual-PPG y Estimación de Presión
%  Arterial mediante Desacoplo Hemodinámico — Procesamiento Individual
% =========================================================================
clear; clc; close all;

%% 1. Configuración del Voluntario y Parámetros Globales
id_sujeto       = 'VOLUNTARIO_03';          % <-- Cambiar por SUJ01..SUJ06
archivo_csv     = [id_sujeto '.csv'];
archivo_bitacora = 'Bitacora_P2_Sujetos.csv';
fs              = 1000;                     % Frecuencia objetivo uniforme (Hz)

if ~isfile(archivo_csv)
    error('No se encontró "%s" en la carpeta actual.', archivo_csv);
end
if ~isfile(archivo_bitacora)
    error('No se encontró "%s". Créala antes de ejecutar el análisis.', archivo_bitacora);
end

% Leer datos antropométricos y de baumanómetro desde la bitácora maestra
bitacora = readtable(archivo_bitacora, 'TextType', 'string');
fila_suj = bitacora(bitacora.ID_Sujeto == string(id_sujeto), :);
assert(height(fila_suj) == 1, 'El ID "%s" no existe o está duplicado en %s.', id_sujeto, archivo_bitacora);

dL_brazo_cm = double(fila_suj.Long_Brazo_cm);
dL_oreja_cm = double(fila_suj.Long_Oreja_cm);
dL_efec_m   = (dL_brazo_cm - dL_oreja_cm) / 100;   % Distancia vascular diferencial [m]

SBP_ref = [double(fila_suj.SBP1); double(fila_suj.SBP2); double(fila_suj.SBP3)];
DBP_ref = [double(fila_suj.DBP1); double(fila_suj.DBP2); double(fila_suj.DBP3)];
FC_ref  = [double(fila_suj.FC1);  double(fila_suj.FC2);  double(fila_suj.FC3)];

%% 2. Carga de Datos Crudos, Eliminación de ZOH e Interpolación Spline (1000 Hz)
data = readtable(archivo_csv, 'CommentStyle', '%');
data = rmmissing(data);

t_s       = (double(data.Tiempo_us) - double(data.Tiempo_us(1))) * 1e-6;
etapa_raw = double(data.Etapa);
ecg_raw   = double(data.ECG);
oreja_zoh = double(data.PPG_OREJA_IR);
dedo_zoh  = double(data.PPG_DEDO_IR);

% Diagnóstico de nivel DC crudo (Objetivo: 40% - 75% de 2^18 = 262,144 cuentas)
dc_oreja_pct = 100 * median(oreja_zoh) / 262144;
dc_dedo_pct  = 100 * median(dedo_zoh)  / 262144;

% Rejilla temporal estrictamente uniforme a 1000 Hz
t_unif   = (t_s(1) : 1/fs : t_s(end))';
ecg_1k   = interp1(t_s, ecg_raw,   t_unif, 'pchip');
etapa_1k = interp1(t_s, etapa_raw, t_unif, 'nearest');

% Extraer exclusivamente muestras reales de interrupción (400 Hz) eliminando ZOH
idx_nueva_oreja = [true; diff(oreja_zoh) ~= 0];
idx_nueva_dedo  = [true; diff(dedo_zoh)  ~= 0];

[t_o_u, iu_o] = unique(t_s(idx_nueva_oreja), 'stable');
[t_d_u, iu_d] = unique(t_s(idx_nueva_dedo),  'stable');
val_o_u = oreja_zoh(idx_nueva_oreja); val_o_u = val_o_u(iu_o);
val_d_u = dedo_zoh(idx_nueva_dedo);   val_d_u = val_d_u(iu_d);

ppg_oreja_1k = interp1(t_o_u, val_o_u, t_unif, 'spline');
ppg_dedo_1k  = interp1(t_d_u, val_d_u, t_unif, 'spline');

fprintf('=========================================================================\n');
fprintf(' ANÁLISIS INDIVIDUAL: %s (%s, %d años, Sexo: %s)\n', ...
    id_sujeto, fila_suj.Iniciales, fila_suj.Edad, fila_suj.Sexo);
fprintf(' dL_brazo = %.1f cm | dL_oreja = %.1f cm | dL_diferencial = %.3f m\n', ...
    dL_brazo_cm, dL_oreja_cm, dL_efec_m);
fprintf(' Nivel DC Crudo -> Oreja: %.1f%% | Dedo: %.1f%% (Rango ideal: 40%%-75%%)\n', ...
    dc_oreja_pct, dc_dedo_pct);
fprintf('=========================================================================\n');

%% 3. Control de Calidad de Señal (SNR mediante PSD de Welch)
N_win  = 4 * fs;          % Ventana Hanning de 4 s (4000 muestras)
N_ovlp = N_win / 2;       % 50% traslape
N_fft  = N_win;
w_hann = hanning(N_win);

% Evaluar sobre las etapas activas del protocolo (Etapas 1, 2 y 3)
mask_act = etapa_1k >= 1;
[Pxx_ecg, f]   = pwelch(detrend(ecg_1k(mask_act)),       w_hann, N_ovlp, N_fft, fs);
[Pxx_oreja, ~] = pwelch(detrend(ppg_oreja_1k(mask_act)), w_hann, N_ovlp, N_fft, fs);
[Pxx_dedo, ~]  = pwelch(detrend(ppg_dedo_1k(mask_act)),  w_hann, N_ovlp, N_fft, fs);

SNR_ecg_dB   = 10 * log10(bandpower(Pxx_ecg, f, [0.5 35], 'psd') / ...
                          bandpower(Pxx_ecg, f, [40 100], 'psd'));
SNR_oreja_dB = 10 * log10(bandpower(Pxx_oreja, f, [0.5 12], 'psd') / ...
                          bandpower(Pxx_oreja, f, [15 35],  'psd'));
SNR_dedo_dB  = 10 * log10(bandpower(Pxx_dedo, f, [0.5 12], 'psd') / ...
                          bandpower(Pxx_dedo, f, [15 35],  'psd'));

fprintf('--- Calidad Espectral (PSD Welch) ---\n');
fprintf('SNR ECG (AD8232)         : %.2f dB\n', SNR_ecg_dB);
fprintf('SNR PPG Proximal (Oreja) : %.2f dB\n', SNR_oreja_dB);
fprintf('SNR PPG Distal (Dedo)    : %.2f dB\n', SNR_dedo_dB);

if (SNR_oreja_dB < 12) || (SNR_dedo_dB < 12)
    warning('REGISTRO RECHAZADO (%s): SNR < 12 dB en al menos un canal PPG.', id_sujeto);
else
    fprintf('ESTADO: Registro ACEPTADO (SNR >= 12 dB en ambos canales PPG).\n');
end

%% 4. Filtrado de Fase Cero (SOS Butterworth + Notch 60 Hz) y Detección Robusta de R
[z_ppg, p_ppg, k_ppg] = butter(4, [0.5 15] / (fs/2), 'bandpass');
[sos_ppg, g_ppg]      = zp2sos(z_ppg, p_ppg, k_ppg);

[z_ecg, p_ecg, k_ecg] = butter(4, [0.5 35] / (fs/2), 'bandpass');
[sos_ecg, g_ecg]      = zp2sos(z_ecg, p_ecg, k_ecg);

% Filtro rechaza-banda de 60 Hz (SOS) para eliminar la modulación de red en el AD8232
[z_notch, p_notch, k_notch] = butter(2, [58.5 61.5] / (fs/2), 'stop');
[sos_notch, g_notch]        = zp2sos(z_notch, p_notch, k_notch);

ecg_sin_60     = filtfilt(sos_notch, g_notch, detrend(ecg_1k));
ecg_filt       = filtfilt(sos_ecg, g_ecg, ecg_sin_60);
ppg_oreja_filt = filtfilt(sos_ppg, g_ppg, detrend(ppg_oreja_1k));
ppg_dedo_filt  = filtfilt(sos_ppg, g_ppg, detrend(ppg_dedo_1k));

% Realce QRS (5 - 22 Hz) con normalización de envolvente local (AGC de 1.2 s)
% Evita perder latidos cuando la amplitud del ECG oscila entre ciclos
[z_qrs, p_qrs, k_qrs] = butter(3, [5 22] / (fs/2), 'bandpass');
[sos_qrs, g_qrs]      = zp2sos(z_qrs, p_qrs, k_qrs);
ecg_qrs               = filtfilt(sos_qrs, g_qrs, ecg_sin_60);

env_qrs      = movmax(abs(ecg_qrs), round(1.2 * fs)) + eps;
ecg_qrs_norm = ecg_qrs ./ env_qrs;
energia_qrs  = movmean([0; diff(ecg_qrs_norm)].^2, round(0.05 * fs));

umbral_qrs = 0.35 * prctile(energia_qrs(mask_act), 95);
[~, locs_qrs] = findpeaks(energia_qrs, ...
    'MinPeakDistance', round(0.42 * fs), ...
    'MinPeakHeight', umbral_qrs);

% Refinar cada complejo al pico R exacto en ecg_filt (+/- 45 ms)
locs_R  = nan(size(locs_qrs));
radio_r = round(0.045 * fs);
for m = 1:length(locs_qrs)
    i1 = max(1, locs_qrs(m) - radio_r);
    i2 = min(length(ecg_filt), locs_qrs(m) + radio_r);
    [~, idx_loc] = max(abs(ecg_filt(i1:i2)));
    locs_R(m) = i1 + idx_loc - 1;
end
locs_R = unique(locs_R);

% Alinear polaridad sistólica de las derivadas ópticas (dPPG/dt > 0 en sístole)
dPPG_oreja = gradient(ppg_oreja_filt, 1/fs);
if skewness(dPPG_oreja(mask_act)) < 0
    ppg_oreja_filt = -ppg_oreja_filt;
    dPPG_oreja     = -dPPG_oreja;
end

dPPG_dedo = gradient(ppg_dedo_filt, 1/fs);
if skewness(dPPG_dedo(mask_act)) < 0
    ppg_dedo_filt = -ppg_dedo_filt;
    dPPG_dedo     = -dPPG_dedo;
end

%% 5. Extracción Fiducial por Prominencia Sistólica (Últimos 40 s de Cada Etapa)
nombres_etapa = {'ETAPA 1 (Reposo)', 'ETAPA 2 (Elev. Piernas)', 'ETAPA 3 (Handgrip)'};
res_etapa     = struct();

for et = 1:3
    idx_et = find(etapa_1k == et);
    assert(~isempty(idx_et), 'No se encontraron muestras marcadas con Etapa = %d.', et);

    t_et      = t_unif(idx_et);
    t_ini_40s = max(t_et(1), t_et(end) - 40.0);
    t_fin_40s = t_et(end);
    mask_40s  = (t_unif >= t_ini_40s) & (t_unif <= t_fin_40s);
    t_win     = t_unif(mask_40s);

    % Detectar todos los frentes sistólicos reales (prominentes) en oreja y dedo
    % Esto impide que la búsqueda caiga en muescas dicróticas o rebotes diastólicos
    d_oreja_w = dPPG_oreja(mask_40s);
    d_dedo_w  = dPPG_dedo(mask_40s);

    prom_o = 0.35 * prctile(d_oreja_w, 95);
    prom_d = 0.35 * prctile(d_dedo_w,  95);

    [~, locs_o] = findpeaks(d_oreja_w, 'MinPeakDistance', round(0.42 * fs), 'MinPeakProminence', prom_o);
    [~, locs_d] = findpeaks(d_dedo_w,  'MinPeakDistance', round(0.42 * fs), 'MinPeakProminence', prom_d);

    t_picos_oreja = t_win(locs_o);
    t_picos_dedo  = t_win(locs_d);

    % Emparejar cada pico R válido de los últimos 40 s con su onda proximal y distal
    locs_R_et = locs_R(t_unif(locs_R) >= t_ini_40s & t_unif(locs_R) <= (t_fin_40s - 0.45));

    PAT_vec   = [];
    dPTT_vec  = [];
    PWV_vec   = [];
    t_R_et    = [];
    t_prox_et = [];
    t_dist_et = [];

    for n = 1:length(locs_R_et)
        t_R_n = t_unif(locs_R_et(n));

        % 1) Primer ascenso sistólico en oreja entre 70 ms y 320 ms tras el pico R
        cand_o = t_picos_oreja(t_picos_oreja >= (t_R_n + 0.070) & t_picos_oreja <= (t_R_n + 0.320));
        if isempty(cand_o), continue; end
        t_prox_n = cand_o(1);

        % 2) Primer ascenso sistólico en dedo entre 20 ms y 180 ms tras la oreja
        cand_d = t_picos_dedo(t_picos_dedo >= (t_prox_n + 0.020) & t_picos_dedo <= (t_prox_n + 0.180));
        if isempty(cand_d), continue; end
        t_dist_n = cand_d(1);

        pat_n  = t_dist_n - t_R_n;       % [s]
        dptt_n = t_dist_n - t_prox_n;    % [s]

        % Validar límites fisiológicos estrictos
        if (pat_n >= 0.140 && pat_n <= 0.380) && (dptt_n >= 0.020 && dptt_n <= 0.180)
            PAT_vec(end+1, 1)   = pat_n * 1000;          % [ms]
            dPTT_vec(end+1, 1)  = dptt_n * 1000;         % [ms]
            PWV_vec(end+1, 1)   = dL_efec_m / dptt_n;    % [m/s]
            t_R_et(end+1, 1)    = t_R_n;
            t_prox_et(end+1, 1) = t_prox_n;
            t_dist_et(end+1, 1) = t_dist_n;
        end
    end

    % Descartar latidos atípicos aislados (> 3 MAD respecto a la mediana de la etapa)
    ok = ~isoutlier(PAT_vec, 'median') & ~isoutlier(dPTT_vec, 'median');
    PAT_vec  = PAT_vec(ok);
    dPTT_vec = dPTT_vec(ok);
    PWV_vec  = PWV_vec(ok);

    res_etapa(et).Etapa         = string(nombres_etapa{et});
    res_etapa(et).Latidos_40s   = length(PAT_vec);
    res_etapa(et).PAT_Media_ms  = round(mean(PAT_vec), 2);
    res_etapa(et).PAT_DE_ms     = round(std(PAT_vec), 2);
    res_etapa(et).dPTT_Media_ms = round(mean(dPTT_vec), 2);
    res_etapa(et).dPTT_DE_ms    = round(std(dPTT_vec), 2);
    res_etapa(et).PWV_Media_ms  = round(mean(PWV_vec), 2);
    res_etapa(et).PWV_DE_ms     = round(std(PWV_vec), 2);
    res_etapa(et).SBP_mmHg      = SBP_ref(et);
    res_etapa(et).DBP_mmHg      = DBP_ref(et);
    res_etapa(et).FC_lpm        = FC_ref(et);

    % Guardar vectores limpios para visualización de fiduciales
    res_etapa(et).t_R    = t_R_et(ok);
    res_etapa(et).t_prox = t_prox_et(ok);
    res_etapa(et).t_dist = t_dist_et(ok);
    res_etapa(et).t_ini  = t_ini_40s;
end

T_etapas = struct2table(res_etapa);
fprintf('\n=========================================================================\n');
fprintf(' DESACOPLO HEMODINÁMICO POR ETAPA (Últimos 40 s) — %s\n', id_sujeto);
fprintf('=========================================================================\n');
disp(T_etapas(:, {'Etapa','Latidos_40s','PAT_Media_ms','PAT_DE_ms', ...
                  'dPTT_Media_ms','dPTT_DE_ms','PWV_Media_ms','PWV_DE_ms','SBP_mmHg','DBP_mmHg'}));

%% 6. Modelado de Regresión Individual (M = 3 Pares de Datos)
x_dptt = T_etapas.dPTT_Media_ms;
x_pat  = T_etapas.PAT_Media_ms;

m_sbp_dptt_lin = ajustarOLS(x_dptt,      SBP_ref);
m_sbp_dptt_log = ajustarOLS(log(x_dptt), SBP_ref);
m_dbp_dptt_lin = ajustarOLS(x_dptt,      DBP_ref);
m_dbp_dptt_log = ajustarOLS(log(x_dptt), DBP_ref);

m_sbp_pat_lin  = ajustarOLS(x_pat,       SBP_ref);
m_sbp_pat_log  = ajustarOLS(log(x_pat),  SBP_ref);
m_dbp_pat_lin  = ajustarOLS(x_pat,       DBP_ref);
m_dbp_pat_log  = ajustarOLS(log(x_pat),  DBP_ref);

Modelo = [
    "SBP = a1 * dPTT + b1";
    "SBP = a2 * ln(dPTT) + b2";
    "DBP = c1 * dPTT + d1";
    "DBP = c2 * ln(dPTT) + d2";
    "SBP = a3 * PAT + b3";
    "SBP = a4 * ln(PAT) + b4";
    "DBP = c3 * PAT + d3";
    "DBP = c4 * ln(PAT) + d4"
];
Pendiente  = round([m_sbp_dptt_lin.a; m_sbp_dptt_log.a; m_dbp_dptt_lin.a; m_dbp_dptt_log.a; ...
                    m_sbp_pat_lin.a;  m_sbp_pat_log.a;  m_dbp_pat_lin.a;  m_dbp_pat_log.a], 4);
Intercepto = round([m_sbp_dptt_lin.b; m_sbp_dptt_log.b; m_dbp_dptt_lin.b; m_dbp_dptt_log.b; ...
                    m_sbp_pat_lin.b;  m_sbp_pat_log.b;  m_dbp_pat_lin.b;  m_dbp_pat_log.b], 2);
R2         = round([m_sbp_dptt_lin.R2; m_sbp_dptt_log.R2; m_dbp_dptt_lin.R2; m_dbp_dptt_log.R2; ...
                    m_sbp_pat_lin.R2;  m_sbp_pat_log.R2;  m_dbp_pat_lin.R2;  m_dbp_pat_log.R2], 4);
RMSE_mmHg  = round([m_sbp_dptt_lin.RMSE; m_sbp_dptt_log.RMSE; m_dbp_dptt_lin.RMSE; m_dbp_dptt_log.RMSE; ...
                    m_sbp_pat_lin.RMSE;  m_sbp_pat_log.RMSE;  m_dbp_pat_lin.RMSE;  m_dbp_pat_log.RMSE], 2);

T_reg_ind = table(Modelo, Pendiente, Intercepto, R2, RMSE_mmHg);
fprintf('\n=========================================================================\n');
fprintf(' MODELOS DE REGRESIÓN INDIVIDUAL (M = 3) — %s\n', id_sujeto);
fprintf('=========================================================================\n');
disp(T_reg_ind);

%% 7. Gráficas de Verificación Individual
% Figura 1: Puntos Fiduciales en Etapa 1 (zoom de 6 segundos)
t_z1 = res_etapa(1).t_ini + 5;
t_z2 = t_z1 + 6;
iz   = (t_unif >= t_z1) & (t_unif <= t_z2);

figure('Name', ['Fiduciales Dual-PPG - ' id_sujeto], 'Color', 'w', 'Position', [80 80 950 560]);
subplot(3,1,1);
plot(t_unif(iz), ecg_filt(iz), 'k'); hold on;
r_vis = res_etapa(1).t_R(res_etapa(1).t_R >= t_z1 & res_etapa(1).t_R <= t_z2);
plot(r_vis, interp1(t_unif, ecg_filt, r_vis), 'ro', 'MarkerFaceColor', 'r', 'MarkerSize', 5);
grid on; ylabel('ECG'); title([id_sujeto ' — Detección de Picos R y Pies de Onda (Etapa 1)'], 'Interpreter', 'none');

subplot(3,1,2);
plot(t_unif(iz), dPPG_oreja(iz), 'b'); hold on;
p_vis = res_etapa(1).t_prox(res_etapa(1).t_prox >= t_z1 & res_etapa(1).t_prox <= t_z2);
plot(p_vis, interp1(t_unif, dPPG_oreja, p_vis), 'bo', 'MarkerFaceColor', 'b', 'MarkerSize', 5);
grid on; ylabel('dPPG_{Oreja}/dt');

subplot(3,1,3);
plot(t_unif(iz), dPPG_dedo(iz), 'r'); hold on;
d_vis = res_etapa(1).t_dist(res_etapa(1).t_dist >= t_z1 & res_etapa(1).t_dist <= t_z2);
plot(d_vis, interp1(t_unif, dPPG_dedo, d_vis), 'rs', 'MarkerFaceColor', 'r', 'MarkerSize', 5);
grid on; ylabel('dPPG_{Dedo}/dt'); xlabel('Tiempo (s)');

% Figura 2: Desacoplo PAT vs dPTT_dual entre Etapas
figure('Name', ['Desacoplo por Etapas - ' id_sujeto], 'Color', 'w', 'Position', [130 130 900 380]);
subplot(1,2,1);
errorbar(1:3, T_etapas.PAT_Media_ms, T_etapas.PAT_DE_ms, '-o', 'LineWidth', 1.5); hold on;
errorbar(1:3, T_etapas.dPTT_Media_ms, T_etapas.dPTT_DE_ms, '-s', 'LineWidth', 1.5);
xticks(1:3); xticklabels({'Etapa 1 (Reposo)', 'Etapa 2 (Piernas)', 'Etapa 3 (Handgrip)'});
ylabel('Tiempo [ms]'); legend('PAT_{dedo} (PEP + PTT)', '\DeltaPTT_{dual} (Sin PEP)', 'Location', 'best');
title('Respuesta Temporal por Maniobra'); grid on;

subplot(1,2,2);
yyaxis left;  plot(1:3, SBP_ref, '-^', 'LineWidth', 1.5); ylabel('SBP [mmHg]');
yyaxis right; plot(1:3, T_etapas.PWV_Media_ms, '--d', 'LineWidth', 1.5); ylabel('PWV_{dual} [m/s]');
xticks(1:3); xticklabels({'Etapa 1', 'Etapa 2', 'Etapa 3'});
title('Presión Sistólica y PWV_{dual}'); grid on;

%% --- Función Auxiliar de Regresión por Mínimos Cuadrados Ordinarios ---
function mod = ajustarOLS(x, y)
    x = x(:); y = y(:);
    M = length(y);
    p = polyfit(x, y, 1);
    mod.a    = p(1);
    mod.b    = p(2);
    mod.yhat = polyval(p, x);
    mod.res  = y - mod.yhat;
    ss_res   = sum(mod.res.^2);
    ss_tot   = sum((y - mean(y)).^2);
    mod.R2   = max(0, 1 - ss_res / max(ss_tot, eps));
    mod.RMSE = sqrt(ss_res / M);
end