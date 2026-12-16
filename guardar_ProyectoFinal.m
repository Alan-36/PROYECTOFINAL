function archivo = guardar_ProyectoFinal(puerto, nombre, modo)
% Ejemplos de uso en Command Window:
%   guardar_ProyectoFinal("COM7", "Piloto_00", "P")       % Piloto de 10 s (calibración LED)
%   guardar_ProyectoFinal("COM7", "P2_AARC_SUJ01", "S")   % Protocolo completo (500 s)

    puerto = string(puerto);
    nombre = string(nombre);
    modo   = upper(string(modo));

    assert(any(modo == ["P","S"]), 'Usa "P" para piloto (10 s) o "S" para protocolo completo (500 s).');
    assert(~isempty(regexp(char(nombre), '^[A-Za-z0-9_-]+$', 'once')), ...
        'Escribe el nombre sin extensión, espacios ni ruta (ej. "P2_AARC_SUJ01").');

    carpeta = fileparts(mfilename('fullpath'));
    if isempty(carpeta), carpeta = pwd; end
    archivo = fullfile(carpeta, nombre + ".csv");

    if isfile(archivo)
        error('Ya existe %s. Usa otro nombre para conservar la toma.', archivo);
    end

    if modo == "P"
        segundos = 10;
    else
        % Secuencia completa del protocolo:
        % Etapa 0 (60s) + Etapa 1 (120s) + Etapa 2 (20s estab + 120s = 140s) + Recup '0' (60s) + Etapa 3 (120s) = 500s
        segundos = 500;
    end

    fprintf('Abriendo %s a 460800 baudios...\n', puerto);
    placa = serialport(puerto, 460800, 'Timeout', 7);
    configureTerminator(placa, "LF");
    cleanupObj = onCleanup(@() cerrarSeguro(placa));
    pause(2.5); % Espera a que el ESP32 reinicie e inicialice ambos buses I2C

    if modo == "P"
        fprintf('Coloca electrodos ECG, pinza en oreja derecha y sensor en dedo índice derecho.\n');
    else
        fprintf('Voluntario sentado en reposo, paño opaco puesto y baumanómetro en brazo izquierdo.\n');
    end
    input('Presiona ENTER para iniciar la captura: ', 's');

    flush(placa, "input");
    writeline(placa, "S"); % Inicia captura en Etapa = 0
    reloj = tic;

    if modo == "P"
        fprintf('Capturando piloto de 10 segundos...\n');
    else
        fprintf('\n[000 s] ETAPA 0 iniciada: Reposo inicial (60 s)...\n');
    end

    % Buffer prealojado (~45 KB/s -> ~23 MB para 500 s)
    buffer = zeros(1, (segundos + 15) * 45000, 'uint8');
    usados = 0;

    % Banderas de transición de etapas y alertas para modo "S"
    etapa_enviada = 0;
    alerta_bp1    = false;
    alerta_bp2    = false;
    alerta_hg     = false;
    enviado_X     = false;
    ultimo_aviso  = -1;

    while true
        t_elap = toc(reloj);

        if t_elap > segundos + 15
            if usados == 0
                error('No llegó ningún dato. Verifica que cargaste Firmware_DualPPG_P2.ino en COM3.');
            end
            error('Faltó el mensaje de cierre %% FIN CAPTURA. Revisa la conexión USB.');
        end

        % Control automático de etapas
        if modo == "P"
            if t_elap >= 10 && ~enviado_X
                writeline(placa, "X");
                enviado_X = true;
            end
        else
            % t = 60 s -> Etapa 1 (Reposo basal, 120 s)
            if t_elap >= 60 && etapa_enviada == 0
                writeline(placa, "1");
                etapa_enviada = 1;
                beep;
                fprintf('\n>>> [060 s] ETAPA 1: Línea Base en Reposo (120 s). Disparar baumanómetro a los 140 s.\n');
            end

            % t = 140 s (80 s dentro de Etapa 1) -> Baumanómetro 1
            if t_elap >= 140 && ~alerta_bp1
                beep; pause(0.15); beep;
                fprintf('*** [140 s] ALERTA ETAPA 1: DISPARAR BAUMANÓMETRO AHORA (Anotar SBP1, DBP1, FC1) ***\n');
                alerta_bp1 = true;
            end

            % t = 180 s -> Etapa 2 (Elevación de piernas: 20 s estabilización + 120 s registro)
            if t_elap >= 180 && etapa_enviada == 1
                writeline(placa, "2");
                etapa_enviada = 2;
                beep;
                fprintf('\n>>> [180 s] ETAPA 2: ELEVAR AMBAS PIERNAS AHORA (45-90 grados). Esperar 20 s estabilización.\n');
            end

            % t = 280 s (20 s estab + 80 s dentro de Etapa 2) -> Baumanómetro 2
            if t_elap >= 280 && ~alerta_bp2
                beep; pause(0.15); beep;
                fprintf('*** [280 s] ALERTA ETAPA 2: DISPARAR BAUMANÓMETRO AHORA (Anotar SBP2, DBP2, FC2) ***\n');
                alerta_bp2 = true;
            end

            % t = 320 s -> Recuperación postural ('0', 60 s sin registro)
            if t_elap >= 320 && etapa_enviada == 2
                writeline(placa, "0");
                etapa_enviada = 4;
                beep;
                fprintf('\n>>> [320 s] RECUPERACIÓN POSTURAL: Bajar pies al suelo y descansar 60 s.\n');
            end

            % t = 380 s -> Etapa 3 (Prensión manual isométrica, 120 s)
            if t_elap >= 380 && etapa_enviada == 4
                writeline(placa, "3");
                etapa_enviada = 3;
                beep;
                fprintf('\n>>> [380 s] ETAPA 3: COMENZAR HANDGRIP AHORA (Esfuerzo 5-6/10 Borg por 75 s).\n');
            end

            % t = 455 s (75 s dentro de Etapa 3) -> Soltar Handgrip + Baumanómetro 3
            if t_elap >= 455 && ~alerta_hg
                beep; pause(0.15); beep;
                fprintf('*** [455 s] ALERTA ETAPA 3: SOLTAR HANDGRIP Y DISPARAR BAUMANÓMETRO (SBP3, DBP3, FC3) ***\n');
                alerta_hg = true;
            end

            % t = 500 s -> Fin del protocolo
            if t_elap >= 500 && ~enviado_X
                writeline(placa, "X");
                enviado_X = true;
                fprintf('\n>>> [500 s] FIN DE PROTOCOLO: Deteniendo ESP32 y procesando archivo...\n');
            end

            % Contador de progreso cada 15 s
            seg_int = floor(t_elap);
            if mod(seg_int, 15) == 0 && seg_int ~= ultimo_aviso && seg_int < 500
                fprintf('    Progreso: %3d / 500 s\n', seg_int);
                ultimo_aviso = seg_int;
            end
        end

        disponibles = placa.NumBytesAvailable;
        if disponibles == 0
            pause(0.005);
            continue;
        end

        anterior = usados;
        usados   = usados + disponibles;
        assert(usados <= numel(buffer), 'Se excedió el tamaño del buffer en memoria.');

        bloque = read(placa, disponibles, "uint8");
        buffer(anterior+1:usados) = bloque(:).';

        cola = char(buffer(max(1, anterior-180):usados));
        if contains(cola, '% FIN CAPTURA') || contains(cola, '# ERROR_CRITICO')
            break;
        end
    end

    clear cleanupObj; % Libera COM3 inmediatamente

    % --- PARSEO Y VALIDACIÓN DE DATOS ---
    texto  = erase(string(char(buffer(1:usados))), char(13));
    lineas = splitlines(strip(texto));

    fallo = lineas(startsWith(lineas, "# ERROR_CRITICO"));
    if ~isempty(fallo)
        error('El ESP32 reportó un fallo de hardware: %s', fallo(1));
    end

    encabezado = "Tiempo_us,Etapa,ECG,PPG_OREJA_IR,PPG_DEDO_IR";
    inicio = find(lineas == encabezado, 1);
    assert(~isempty(inicio), 'No se recibió el encabezado CSV esperado.');

    cuerpo = lineas(inicio+1:end);
    cuerpo = cuerpo(~startsWith(cuerpo, "%") & ~startsWith(cuerpo, "#") & strlength(cuerpo) > 0);
    filas  = cellstr(cuerpo);

    formatoOK = regexp(filas, '^\d+,[0-3],\d+,\d+,\d+$', 'once');
    filas = filas(~cellfun('isempty', formatoOK));
    n = numel(filas);
    assert(n > 100, 'Se recibieron muy pocas muestras válidas.');

    datos = sscanf(sprintf('%s\n', filas{:}), '%f,%f,%f,%f,%f', [5 Inf]).';

    tabla = array2table(datos, 'VariableNames', ...
        {'Tiempo_us', 'Etapa', 'ECG', 'PPG_OREJA_IR', 'PPG_DEDO_IR'});
    writetable(tabla, archivo, 'Delimiter', ',');

    % --- DIAGNÓSTICO INMEDIATO DE CALIDAD ---
    t_s       = (datos(:,1) - datos(1,1)) / 1e6;
    fs_real   = (n - 1) / t_s(end);
    pct_oreja = 100 * median(datos(:,4)) / 262143;
    pct_dedo  = 100 * median(datos(:,5)) / 262143;

    fprintf('\n============================================================\n');
    fprintf('CSV guardado en: %s\n', archivo);
    fprintf('Muestras totales   : %d (Frecuencia efectiva: %.2f Hz)\n', n, fs_real);
    fprintf('Nivel DC Oreja IR  : %.1f %% del rango (Objetivo: 40%% - 75%%)\n', pct_oreja);
    fprintf('Nivel DC Dedo IR   : %.1f %% del rango (Objetivo: 40%% - 75%%)\n', pct_dedo);
    if pct_oreja < 40 || pct_oreja > 75
        warning('Ajusta LED_BRIGHTNESS_OREJA en el .ino (0x1F a 0x3F) para centrar Oreja en 40%%-75%%.');
    end
    if pct_dedo < 40 || pct_dedo > 75
        warning('Ajusta LED_BRIGHTNESS_DEDO en el .ino (0x1F a 0x3F) para centrar Dedo en 40%%-75%%.');
    end
    fprintf('============================================================\n');

    % --- VISTA PREVIA GRÁFICA ---
    ver = t_s >= max(0, t_s(end) - 5); % Últimos 5 segundos
    figure('Name', ['Verificación: ' char(nombre)]);
    subplot(3,1,1);
    plot(t_s(ver), datos(ver,3)); grid on;
    ylabel('ECG (ADC)'); title(['ECG Derivación I — ' char(nombre)], 'Interpreter', 'none');

    subplot(3,1,2);
    plot(t_s(ver), datos(ver,4) - median(datos(ver,4))); grid on;
    ylabel('\Delta IR Oreja'); title(sprintf('PPG Proximal Oreja (DC = %.1f%%)', pct_oreja));

    subplot(3,1,3);
    plot(t_s(ver), datos(ver,5) - median(datos(ver,5))); grid on;
    ylabel('\Delta IR Dedo'); xlabel('Tiempo (s)');
    title(sprintf('PPG Distal Dedo (DC = %.1f%%)', pct_dedo));
end

function cerrarSeguro(placa)
    try
        writeline(placa, "X");
        clear placa;
    catch
    end
end