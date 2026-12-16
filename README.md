# Medición Diferencial Dual-PPG y Estimación de Presión Arterial mediante Desacoplo Hemodinámico

**Autor:** Alan Antonio Romero Cruz (`AARC`)  
**Experiencia Educativa:** Instrumentación Biomédica  
**Plataforma:** ESP32 (Dual-I2C + ADC 12 bits) & MATLAB  

## Descripción del Proyecto
Sistema autónomo de adquisición biomédica síncrona a $1000\text{ Hz}$ que integra electrocardiografía en Derivación I (**AD8232**) y fotopletismografía infrarroja dual (**MAX30102** a $400\text{ Hz}$ con lectura por interrupción hardware `INT`) en el lóbulo de la oreja derecha (sitio proximal) y el dedo índice derecho (sitio distal). El protocolo evalúa en $N = 6$ voluntarios ($3$ hombres, $3$ mujeres; $M = 18$ pares) el desacoplo en modo común del Periodo de Pre-Eyección ($\text{PEP}$) a través de tres etapas:
1. **Etapa 1:** Reposo basal sedente.
2. **Etapa 2:** Elevación pasiva de piernas a $45^\circ$ (modulación de precarga/PEP).
3. **Etapa 3:** Prensión manual isométrica (*Handgrip*).

## Estructura del Repositorio
* `Bitacora_P2_Sujetos.csv`: Registro maestro con $17$ columnas de datos demográficos, antropometría arterial ($\Delta L_{\text{efec}} = L_{\text{brazo}} - L_{\text{oreja}}$) y lecturas oscilométricas de referencia ($\text{SBP}$, $\text{DBP}$, $\text{FC}$) por etapa.
* `P2_AARC_SUJ01.csv` – `P2_AARC_SUJ06.csv`: Registros crudos sincronizados (`Tiempo_us,Etapa,ECG,PPG_OREJA_IR,PPG_DEDO_IR`) de los $6$ voluntarios.
* `Proc_ProyectoFinal_Individual.m`: Script en MATLAB para reconstrucción `spline` ($1000\text{ Hz}$), validación espectral de Welch ($\text{SNR} \ge 12\text{ dB}$), filtrado Butterworth de fase cero y análisis individual ($M = 3$).
* `analisis_grupal_ProyectoFinal_N6.m`: Procesamiento grupal consolidado ($N = 6, M = 18$), pruebas $t$ pareadas, regresiones lineales/logarítmicas y exportación de figuras a $300\text{ dpi}$.
* `firmware/`: Código fuente en Arduino/ESP32 (`Firmware_DualPPG_P2.ino`) con buses $\text{I}^2\text{C}$ independientes (`Wire` y `Wire1`).
* `Reporte_IEEE_ProyectoFinal_AARC.pdf`: Artículo técnico en formato doble columna IEEE.
