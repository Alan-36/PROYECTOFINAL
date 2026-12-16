%% ========================================================================
%  ANÁLISIS GRUPAL PROYECTO FINAL — DUAL-PPG + ECG (N = 6, M = 18 PARES)
%  Procesamiento para P2_AARC_SUJ01.csv ... SUJ06.csv
% =========================================================================
clear; clc; close all;

prefijo_alu = 'P2_AARC';
num_sujetos = 6;
fs          = 1000;   % Frecuencia uniforme de reconstrucción [Hz]

bitacora = readtable('Bitacora_P2_Sujetos.csv', 'TextType', 'string');

% Diseño de filtros de fase cero (Butterworth 4.º orden en SOS + Notch 60 Hz)
wo = 60 / (fs/2);
[b_notch, a_notch] = iirnotch(wo, wo / 35);

[z_p, p_p, k_p] = butter(4, [0.5 15] / (fs/2), 'bandpass');
[sos_ppg, g_ppg] = zp2sos(z_p, p_p, k_p);

[z_e, p_e, k_e] = butter(4, [0.5 35] / (fs/2), 'bandpass');
[sos_ecg, g_ecg] = zp2sos(z_e, p_e, k_e);

[z_q, p_q, k_q] = butter(3, [5 22] / (fs/2), 'bandpass');
[sos_qrs, g_qrs] = zp2sos(z_q, p_q, k_q);

% Estructuras acumuladoras
tabla1_rows = struct([]);
pares_rows  = struct([]);
reg_ind_m3  = struct([]);

PAT_mat  = nan(num_sujetos, 3);
dPTT_mat = nan(num_sujetos, 3);
PWV_mat  = nan(num_sujetos, 3);
SBP_mat  = nan(num_sujetos, 3);
DBP_mat  = nan(num_sujetos, 3);
FC_mat   = nan(num_sujetos, 3);

fprintf('========================================================================\n');
fprintf(' INICIANDO PROCESAMIENTO GRUPAL PROYECTO FINAL (N = %d | M = %d PARES)\n', ...
    num_sujetos, num_sujetos * 3);
fprintf('========================================================================\n');

idx_par = 0;

for s = 1:num_sujetos
    id_str  = sprintf('%s_SUJ%02d', prefijo_alu, s);
    archivo = sprintf('%s.csv', id_str);

    fila_b = bitacora(bitacora.ID_Sujeto == string(id_str), :);
    if isempty(fila_b)
        error('No se encontró %s en Bitacora_P2_Sujetos.csv.', id_str);
    end

    % 1. Cargar señal cruda ignorando comentarios '% FIN CAPTURA'
    raw = readmatrix(archivo, 'NumHeaderLines', 1, 'CommentStyle', '%');
    raw = rmmissing(raw);

    t_s       = (raw(:,1) - raw(1,1)) / 1e6;
    etapa_raw = raw(:,2);
    ecg_raw   = raw(:,3);
    ppg_o_raw = raw(:,4);
    ppg_d_raw = raw(:,5);

    % Nivel DC respecto al ADC de 18 bits (2^18 - 1 = 262143)
    dc_o_pct = 100 * median(ppg_o_raw) / 262143;
    dc_d_pct = 100 * median(ppg_d_raw) / 262143;

    % 2. Eliminación de ZOH e interpolación spline a 1000 Hz
    t_unif   = (t_s(1) : 1/fs : t_s(end))';
    [tu_e, ie] = unique(t_s, 'stable');
    ecg_1k   = interp1(tu_e, ecg_raw(ie),   t_unif, 'pchip');
    etapa_1k = interp1(tu_e, etapa_raw(ie), t_unif, 'nearest');

    idx_no = [true; diff(ppg_o_raw) ~= 0];
    idx_nd = [true; diff(ppg_d_raw) ~= 0];
    [tu_o, io] = unique(t_s(idx_no), 'stable'); vo_u = ppg_o_raw(idx_no); vo_u = vo_u(io);
    [tu_d, id] = unique(t_s(idx_nd), 'stable'); vd_u = ppg_d_raw(idx_nd); vd_u = vd_u(id);

    ppg_o_1k = interp1(tu_o, vo_u, t_unif, 'spline');
    ppg_d_1k = interp1(tu_d, vd_u, t_unif, 'spline');

    % 3. Control de calidad espectral (PSD de Welch: Hanning 4 s, 50% traslape)
    [Pxx_e, f_w] = pwelch(detrend(ecg_1k),   hanning(4000), 2000, 4000, fs);
    [Pxx_o, ~]   = pwelch(detrend(ppg_o_1k), hanning(4000), 2000, 4000, fs);
    [Pxx_d, ~]   = pwelch(detrend(ppg_d_1k), hanning(4000), 2000, 4000, fs);

    snr_ecg = 10 * log10(bandpower(Pxx_e, f_w, [0.5 35], 'psd') / bandpower(Pxx_e, f_w, [40 100], 'psd'));
    snr_o   = 10 * log10(bandpower(Pxx_o, f_w, [0.5 12], 'psd') / bandpower(Pxx_o, f_w, [15 35],  'psd'));
    snr_d   = 10 * log10(bandpower(Pxx_d, f_w, [0.5 12], 'psd') / bandpower(Pxx_d, f_w, [15 35],  'psd'));

    dL_cm = fila_b.Long_Brazo_cm - fila_b.Long_Oreja_cm;
    dL_m  = dL_cm / 100;

    tabla1_rows(s).Sujeto       = string(sprintf('SUJ%02d', s));
    tabla1_rows(s).Iniciales    = fila_b.Iniciales;
    tabla1_rows(s).Sexo         = fila_b.Sexo;
    tabla1_rows(s).dL_Efec_cm   = round(dL_cm, 1);
    tabla1_rows(s).DC_Oreja_pct = round(dc_o_pct, 1);
    tabla1_rows(s).DC_Dedo_pct  = round(dc_d_pct, 1);
    tabla1_rows(s).SNR_ECG_dB   = round(snr_ecg, 2);
    tabla1_rows(s).SNR_Oreja_dB = round(snr_o, 2);
    tabla1_rows(s).SNR_Dedo_dB  = round(snr_d, 2);

    % 4. Filtrado de fase cero y primera derivada normalizada
    ecg_notch  = filtfilt(b_notch, a_notch, detrend(ecg_1k));
    ecg_qrs    = filtfilt(sos_qrs, g_qrs, ecg_notch);
    ppg_o_filt = filtfilt(sos_ppg, g_ppg, detrend(ppg_o_1k));
    ppg_d_filt = filtfilt(sos_ppg, g_ppg, detrend(ppg_d_1k));

    dPPG_o = gradient(ppg_o_filt, 1/fs);
    dPPG_d = gradient(ppg_d_filt, 1/fs);

    if abs(min(dPPG_o)) > max(dPPG_o), dPPG_o = -dPPG_o; end
    if abs(min(dPPG_d)) > max(dPPG_d), dPPG_d = -dPPG_d; end

    % Referencias del baumanómetro por etapa
    sbp_vec = [fila_b.SBP1, fila_b.SBP2, fila_b.SBP3];
    dbp_vec = [fila_b.DBP1, fila_b.DBP2, fila_b.DBP3];
    fc_vec  = [fila_b.FC1,  fila_b.FC2,  fila_b.FC3];

    % 5. Extracción fiducial en los últimos 40 s de cada etapa (E1, E2, E3)
    for e = 1:3
        mask_e = (etapa_1k == e);
        t_e    = t_unif(mask_e);
        win40  = mask_e & (t_unif >= (t_e(end) - 40));

        t_w   = t_unif(win40);
        qrs_w = ecg_qrs(win40);
        do_w  = dPPG_o(win40);
        dd_w  = dPPG_d(win40);

        % Detección robusta de picos R
        prom_qrs = 0.55 * std(qrs_w);
        [~, locs_R] = findpeaks(qrs_w, 'MinPeakDistance', round(0.42 * fs), ...
            'MinPeakProminence', prom_qrs);
        t_R = t_w(locs_R);

        pat_list  = [];
        dptt_list = [];

        for k = 1:length(t_R)
            tr = t_R(k);

            % Pie de onda proximal (Oreja): [80 ms, 250 ms] post-R
            idx_o = find(t_w >= (tr + 0.080) & t_w <= (tr + 0.250));
            if isempty(idx_o), continue; end
            [~, im_o] = max(do_w(idx_o));
            t_prox = t_w(idx_o(im_o));

            % Pie de onda distal (Dedo): [30 ms post-oreja, 360 ms post-R]
            idx_d = find(t_w >= (t_prox + 0.030) & t_w <= (tr + 0.360));
            if isempty(idx_d), continue; end
            [~, im_d] = max(dd_w(idx_d));
            t_dist = t_w(idx_d(im_d));

            pat_k  = t_dist - tr;
            dptt_k = t_dist - t_prox;

            % Criterio fisiológico estándar uniforme para los 6 sujetos
            if pat_k >= 0.150 && pat_k <= 0.380 && dptt_k >= 0.035 && dptt_k <= 0.135
                pat_list(end+1)  = pat_k;  %#ok<AGROW>
                dptt_list(end+1) = dptt_k; %#ok<AGROW>
            end
        end

        % Depuración de latidos aislados atípicos (> 3 MAD)
        if numel(dptt_list) > 5
            ok = ~isoutlier(dptt_list, 'median') & ~isoutlier(pat_list, 'median');
            pat_list  = pat_list(ok);
            dptt_list = dptt_list(ok);
        end

        pwv_list = dL_m ./ dptt_list;

        PAT_mat(s, e)  = mean(pat_list)  * 1000;
        dPTT_mat(s, e) = mean(dptt_list) * 1000;
        PWV_mat(s, e)  = mean(pwv_list);
        SBP_mat(s, e)  = sbp_vec(e);
        DBP_mat(s, e)  = dbp_vec(e);
        FC_mat(s, e)   = fc_vec(e);

        idx_par = idx_par + 1;
        pares_rows(idx_par).Sujeto      = string(sprintf('SUJ%02d', s));
        pares_rows(idx_par).Etapa       = e;
        pares_rows(idx_par).Latidos     = numel(dptt_list);
        pares_rows(idx_par).PAT_ms      = round(PAT_mat(s, e), 2);
        pares_rows(idx_par).PAT_DE_ms   = round(std(pat_list) * 1000, 2);
        pares_rows(idx_par).dPTT_ms     = round(dPTT_mat(s, e), 2);
        pares_rows(idx_par).dPTT_DE_ms  = round(std(dptt_list) * 1000, 2);
        pares_rows(idx_par).PWV_m_s     = round(PWV_mat(s, e), 2);
        pares_rows(idx_par).SBP_mmHg    = sbp_vec(e);
        pares_rows(idx_par).DBP_mmHg    = dbp_vec(e);
        pares_rows(idx_par).FC_lpm      = fc_vec(e);
    end

    % 6. Regresión Individual (M = 3)
    x_dptt = dPTT_mat(s, :)';
    x_pat  = PAT_mat(s, :)';
    y_sbp  = SBP_mat(s, :)';
    y_dbp  = DBP_mat(s, :)';

    [a1, b1, r2_s_dptt, rmse_s_dptt] = ajustar_ols(x_dptt, y_sbp);
    [a3, b3, r2_s_pat,  rmse_s_pat]  = ajustar_ols(x_pat,  y_sbp);
    [c1, d1, r2_d_dptt, rmse_d_dptt] = ajustar_ols(x_dptt, y_dbp);
    [c3, d3, r2_d_pat,  rmse_d_pat]  = ajustar_ols(x_pat,  y_dbp);

    reg_ind_m3(s).Sujeto         = string(sprintf('SUJ%02d', s));
    reg_ind_m3(s).a1_SBP_dPTT    = round(a1, 4);
    reg_ind_m3(s).b1_SBP_dPTT    = round(b1, 2);
    reg_ind_m3(s).R2_SBP_dPTT    = round(r2_s_dptt, 4);
    reg_ind_m3(s).RMSE_SBP_dPTT  = round(rmse_s_dptt, 2);
    reg_ind_m3(s).R2_SBP_PAT     = round(r2_s_pat, 4);
    reg_ind_m3(s).RMSE_SBP_PAT   = round(rmse_s_pat, 2);
    reg_ind_m3(s).c1_DBP_dPTT    = round(c1, 4);
    reg_ind_m3(s).d1_DBP_dPTT    = round(d1, 2);
    reg_ind_m3(s).R2_DBP_dPTT    = round(r2_d_dptt, 4);
    reg_ind_m3(s).RMSE_DBP_dPTT  = round(rmse_d_dptt, 2);
    reg_ind_m3(s).R2_DBP_PAT     = round(r2_d_pat, 4);
    reg_ind_m3(s).RMSE_DBP_PAT   = round(rmse_d_pat, 2);

    fprintf('[OK] SUJ%02d | SNR_ECG: %.1f dB | SNR_Oreja: %.1f dB | SNR_Dedo: %.1f dB | dPTT E1->E2->E3: %.1f -> %.1f -> %.1f ms\n', ...
        s, snr_ecg, snr_o, snr_d, dPTT_mat(s,1), dPTT_mat(s,2), dPTT_mat(s,3));
end

%% ========================================================================
%  TABLA 1 (IEEE): CALIDAD DE SEÑAL Y ANTROPOMETRÍA
% =========================================================================
T1 = struct2table(tabla1_rows);
fprintf('\n========================================================================\n');
fprintf(' TABLA 1 (IEEE): CALIDAD DE SEÑAL (SNR) Y ANTROPOMETRÍA (N = %d)\n', num_sujetos);
fprintf('========================================================================\n');
disp(T1);

%% ========================================================================
%  TABLA 2 (IEEE): DESACOPLO HEMODINÁMICO GRUPAL POR ETAPA (N = 6)
% =========================================================================
vars_t2 = {'PAT_ms'; 'dPTT_ms'; 'PWV_m_s'; 'SBP_mmHg'; 'DBP_mmHg'; 'FC_lpm'};
mats_t2 = {PAT_mat, dPTT_mat, PWV_mat, SBP_mat, DBP_mat, FC_mat};

E1_Media = zeros(6,1); E1_DE = zeros(6,1);
E2_Media = zeros(6,1); E2_DE = zeros(6,1);
E3_Media = zeros(6,1); E3_DE = zeros(6,1);
p_E1_vs_E2 = zeros(6,1);
p_E1_vs_E3 = zeros(6,1);

for m = 1:6
    M_cur = mats_t2{m};
    E1_Media(m) = round(mean(M_cur(:,1), 'omitnan'), 2);
    E1_DE(m)    = round(std(M_cur(:,1),  'omitnan'), 2);
    E2_Media(m) = round(mean(M_cur(:,2), 'omitnan'), 2);
    E2_DE(m)    = round(std(M_cur(:,2),  'omitnan'), 2);
    E3_Media(m) = round(mean(M_cur(:,3), 'omitnan'), 2);
    E3_DE(m)    = round(std(M_cur(:,3),  'omitnan'), 2);
    [~, p12]    = ttest(M_cur(:,1), M_cur(:,2));
    [~, p13]    = ttest(M_cur(:,1), M_cur(:,3));
    p_E1_vs_E2(m) = round(p12, 4);
    p_E1_vs_E3(m) = round(p13, 4);
end

T2 = table(E1_Media, E1_DE, E2_Media, E2_DE, E3_Media, E3_DE, p_E1_vs_E2, p_E1_vs_E3, ...
    'RowNames', vars_t2);

fprintf('\n========================================================================\n');
fprintf(' TABLA 2 (IEEE): DESACOPLO HEMODINÁMICO GRUPAL POR ETAPA (N = %d)\n', num_sujetos);
fprintf('========================================================================\n');
disp(T2);

%% ========================================================================
%  TABLA 3 (IEEE): REGRESIONES DE COHORTE AGRUPADA (N = 6, M = 18 PARES)
% =========================================================================
T_pares = struct2table(pares_rows);
dptt_all = T_pares.dPTT_ms;
pat_all  = T_pares.PAT_ms;
sbp_all  = T_pares.SBP_mmHg;
dbp_all  = T_pares.DBP_mmHg;

modelos_nombre = [
    "SBP = a1 * dPTT_dual + b1";
    "SBP = a2 * ln(dPTT_dual) + b2";
    "DBP = c1 * dPTT_dual + d1";
    "DBP = c2 * ln(dPTT_dual) + d2";
    "SBP = a3 * PAT_dedo + b3";
    "SBP = a4 * ln(PAT_dedo) + b4";
    "DBP = c3 * PAT_dedo + d3";
    "DBP = c4 * ln(PAT_dedo) + d4"
];

X_list = {dptt_all, log(dptt_all), dptt_all, log(dptt_all), ...
          pat_all,  log(pat_all),  pat_all,  log(pat_all)};
Y_list = {sbp_all, sbp_all, dbp_all, dbp_all, ...
          sbp_all, sbp_all, dbp_all, dbp_all};

Coef_a_c = zeros(8,1); Coef_b_d = zeros(8,1);
R2_Grupal = zeros(8,1); RMSE_Grupal_mmHg = zeros(8,1);
Y_est_all = cell(8,1);

for idx_m = 1:8
    [pend, inter, r2_g, rmse_g, y_hat] = ajustar_ols(X_list{idx_m}, Y_list{idx_m});
    Coef_a_c(idx_m)         = round(pend, 4);
    Coef_b_d(idx_m)         = round(inter, 2);
    R2_Grupal(idx_m)        = round(r2_g, 4);
    RMSE_Grupal_mmHg(idx_m) = round(rmse_g, 2);
    Y_est_all{idx_m}        = y_hat;
end

T3 = table(modelos_nombre, Coef_a_c, Coef_b_d, R2_Grupal, RMSE_Grupal_mmHg, ...
    'VariableNames', {'Modelo_Grupal', 'Coef_a_c', 'Coef_b_d', 'R2_Grupal', 'RMSE_Grupal_mmHg'});

fprintf('\n========================================================================\n');
fprintf(' TABLA 3 (IEEE): REGRESIONES DE COHORTE AGRUPADA (N = %d, M = %d PARES)\n', ...
    num_sujetos, height(T_pares));
fprintf('========================================================================\n');
disp(T3);

%% ========================================================================
%  EXPORTACIÓN A EXCEL Y GRÁFICAS IEEE A 300 DPI
% =========================================================================
archivo_xlsx = 'Resultados_ProyectoFinal_N6.xlsx';
writetable(T1,                    archivo_xlsx, 'Sheet', 'Tabla1_Calidad_SNR');
writetable(T_pares,               archivo_xlsx, 'Sheet', 'Resumen_Individual_18Pares');
writetable(T2,                    archivo_xlsx, 'Sheet', 'Tabla2_Desacoplo_Etapas', 'WriteRowNames', true);
writetable(T3,                    archivo_xlsx, 'Sheet', 'Tabla3_Regresion_Grupal_M18');
writetable(struct2table(reg_ind_m3), archivo_xlsx, 'Sheet', 'Regresion_Individual_M3');

% --- FIGURA 1: Desacoplo Hemodinámico N=6 ---
f1 = figure('Name', 'Figure 1: Desacoplo Hemodinamico N=6', 'Color', 'w', 'Position', [80 120 1280 430]);

subplot(1,3,1);
h1 = errorbar(1:3, E1_Media(1)*[1 0 0]+[0 E2_Media(1) E3_Media(1)], [E1_DE(1) E2_DE(1) E3_DE(1)], ...
    '-o', 'Color', [0.85 0.33 0.10], 'LineWidth', 1.6, 'MarkerFaceColor', 'w', 'MarkerSize', 6); hold on;
h2 = errorbar(1:3, [E1_Media(2) E2_Media(2) E3_Media(2)], [E1_DE(2) E2_DE(2) E3_DE(2)], ...
    '-s', 'Color', [0.00 0.45 0.74], 'LineWidth', 1.6, 'MarkerFaceColor', 'w', 'MarkerSize', 6);
grid on; xlim([0.7 3.3]); ylim([0 400]);
set(gca, 'XTick', 1:3, 'XTickLabel', {'Etapa 1', 'Etapa 2', 'Etapa 3'});
ylabel('Intervalo Temporal [ms]');
title('(a) Desacoplo de PEP');
legend([h1, h2], {'PAT_{dedo} (Con PEP)', '\DeltaPTT_{dual} (Sin PEP)'}, 'Location', 'north');

subplot(1,3,2);
errorbar(1:3, [E1_Media(3) E2_Media(3) E3_Media(3)], [E1_DE(3) E2_DE(3) E3_DE(3)], ...
    '-d', 'Color', [0.13 0.55 0.33], 'LineWidth', 1.6, 'MarkerFaceColor', 'w', 'MarkerSize', 6);
grid on; xlim([0.7 3.3]); ylim([0 max([E1_Media(3)+E1_DE(3), E2_Media(3)+E2_DE(3), E3_Media(3)+E3_DE(3)])*1.25]);
set(gca, 'XTick', 1:3, 'XTickLabel', {'Etapa 1', 'Etapa 2', 'Etapa 3'});
ylabel('PWV_{dual} [m/s]');
title('(b) Velocidad de Onda de Pulso');

subplot(1,3,3);
h_sbp = errorbar(1:3, [E1_Media(4) E2_Media(4) E3_Media(4)], [E1_DE(4) E2_DE(4) E3_DE(4)], ...
    '-^', 'Color', [0.49 0.18 0.56], 'LineWidth', 1.6, 'MarkerFaceColor', 'w', 'MarkerSize', 6); hold on;
h_dbp = errorbar(1:3, [E1_Media(5) E2_Media(5) E3_Media(5)], [E1_DE(5) E2_DE(5) E3_DE(5)], ...
    '-v', 'Color', [0.87 0.55 0.08], 'LineWidth', 1.6, 'MarkerFaceColor', 'w', 'MarkerSize', 6);
grid on; xlim([0.7 3.3]);
set(gca, 'XTick', 1:3, 'XTickLabel', {'Etapa 1', 'Etapa 2', 'Etapa 3'});
ylabel('Presión Arterial [mmHg]');
title('(c) Referencia Oscilométrica');
legend([h_sbp, h_dbp], {'SBP', 'DBP'}, 'Location', 'best');

exportgraphics(f1, 'Figura1_Desacoplo_Hemodinamico_N6.png', 'Resolution', 300);

% --- FIGURA 2: Dispersión y Regresión M=18 ---
f2 = figure('Name', 'Figure 2: Dispersion Regresion M=18', 'Color', 'w', 'Position', [100 80 1050 760]);
etapas_col = {'b', 'g', 'r'};
etapas_mk  = {'o', 's', 'd'};
etapas_lbl = {'E1 Reposo', 'E2 Piernas', 'E3 Handgrip'};

cfg_f2 = {
    dptt_all, sbp_all, 1, 2, '\DeltaPTT_{dual} [ms]', 'SBP [mmHg]', '(a) SBP vs \DeltaPTT_{dual}';
    pat_all,  sbp_all, 5, 6, 'PAT_{dedo} [ms]',      'SBP [mmHg]', '(b) SBP vs PAT_{dedo}';
    dptt_all, dbp_all, 3, 4, '\DeltaPTT_{dual} [ms]', 'DBP [mmHg]', '(c) DBP vs \DeltaPTT_{dual}';
    pat_all,  dbp_all, 7, 8, 'PAT_{dedo} [ms]',      'DBP [mmHg]', '(d) DBP vs PAT_{dedo}'
};

for p = 1:4
    subplot(2,2,p); hold on; grid on;
    xv = cfg_f2{p,1}; yv = cfg_f2{p,2};
    m_lin = cfg_f2{p,3}; m_log = cfg_f2{p,4};
    hs = gobjects(1,5);
    for e = 1:3
        sel = (T_pares.Etapa == e);
        hs(e) = scatter(xv(sel), yv(sel), 36, etapas_col{e}, etapas_mk{e}, 'LineWidth', 1.1);
    end
    xg = linspace(min(xv)*0.95, max(xv)*1.05, 100)';
    hs(4) = plot(xg, Coef_a_c(m_lin)*xg + Coef_b_d(m_lin), '-k',  'LineWidth', 1.5);
    hs(5) = plot(xg, Coef_a_c(m_log)*log(xg) + Coef_b_d(m_log), '--k', 'LineWidth', 1.3);
    xlabel(cfg_f2{p,5}); ylabel(cfg_f2{p,6});
    title(sprintf('%s (R^2_{lin}=%.2f, RMSE=%.1f)', cfg_f2{p,7}, R2_Grupal(m_lin), RMSE_Grupal_mmHg(m_lin)));
    legend(hs, [etapas_lbl, {'Lineal', 'Logarítmico'}], 'Location', 'best', 'FontSize', 8);
end

exportgraphics(f2, 'Figura2_Dispersion_Regresion_M18.png', 'Resolution', 300);

% --- FIGURA 3: Residuales de Regresión M=18 ---
f3 = figure('Name', 'Figure 3: Residuales Regresion M=18', 'Color', 'w', 'Position', [120 140 1120 440]);

subplot(1,2,1); hold on; grid on;
h_r1 = scatter(Y_est_all{1}, sbp_all - Y_est_all{1}, 42, [0.00 0.45 0.74], 'filled');
h_r2 = scatter(Y_est_all{5}, sbp_all - Y_est_all{5}, 42, [0.85 0.33 0.10], 'd', 'LineWidth', 1.1);
yline(0, '--k', 'LineWidth', 1.1);
xlabel('SBP Estimada [mmHg]'); ylabel('Residual (SBP_{ref} - SBP_{est}) [mmHg]');
title('(a) Residuales de SBP (M = 18)');
legend([h_r1, h_r2], {sprintf('\\DeltaPTT_{dual} (RMSE=%.2f)', RMSE_Grupal_mmHg(1)), ...
                     sprintf('PAT_{dedo} (RMSE=%.2f)', RMSE_Grupal_mmHg(5))}, 'Location', 'best');

subplot(1,2,2); hold on; grid on;
h_r3 = scatter(Y_est_all{3}, dbp_all - Y_est_all{3}, 42, [0.00 0.45 0.74], 'filled');
h_r4 = scatter(Y_est_all{7}, dbp_all - Y_est_all{7}, 42, [0.85 0.33 0.10], 'd', 'LineWidth', 1.1);
yline(0, '--k', 'LineWidth', 1.1);
xlabel('DBP Estimada [mmHg]'); ylabel('Residual (DBP_{ref} - DBP_{est}) [mmHg]');
title('(b) Residuales de DBP (M = 18)');
legend([h_r3, h_r4], {sprintf('\\DeltaPTT_{dual} (RMSE=%.2f)', RMSE_Grupal_mmHg(3)), ...
                     sprintf('PAT_{dedo} (RMSE=%.2f)', RMSE_Grupal_mmHg(7))}, 'Location', 'best');

exportgraphics(f3, 'Figura3_Residuales_Regresion_M18.png', 'Resolution', 300);
fprintf('\nExportación completa: %s y figuras PNG a 300 dpi.\n', archivo_xlsx);

%% ========================================================================
%  FUNCIÓN AUXILIAR DE REGRESIÓN LINEAL ORDINARIA (OLS)
% =========================================================================
function [pend, inter, r2, rmse, y_hat] = ajustar_ols(x, y)
    X = [x, ones(size(x))];
    beta = X \ y;
    pend = beta(1);
    inter = beta(2);
    y_hat = X * beta;
    res = y - y_hat;
    ss_res = sum(res.^2);
    ss_tot = sum((y - mean(y)).^2);
    r2 = 1 - (ss_res / max(ss_tot, eps));
    rmse = sqrt(mean(res.^2));
end
