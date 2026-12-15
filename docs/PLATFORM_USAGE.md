# Consumo de plataforma en la Junta

El panel de consumo solo se entrega a perfiles `admin` mediante la Edge Function
`platform-usage`. La clave de gestión nunca llega a Flutter ni al panel Angular.

## Activación

1. En Supabase Dashboard > Account > Access Tokens crea un token **scoped** para
   el proyecto Cofradeo, con el permiso de solo lectura `database_read`.
2. Añade estos secretos a la Edge Function:

   ```text
   COFRADEO_MANAGEMENT_API_TOKEN=sbp_fc...
   COFRADEO_PROJECT_REF=dcsxgppprfedrsrtbatx
   ```

   Opcionalmente, si el proyecto no usa el plan Free, configura las cuotas
   reales en bytes:

   ```text
   DATABASE_LIMIT_BYTES=...
   STORAGE_LIMIT_BYTES=...
   ```

3. Despliega la función:

   ```text
   supabase functions deploy platform-usage
   ```

El módulo enseña tamaño actual de la base de datos, espacio de Storage, número
de archivos y desglose por bucket. Las cuotas predeterminadas reflejan el plan
Free: 500 MB de base de datos y 1 GB de archivos. Las barras avisan al 70 %,
85 % y 95 %.

No intenta representar egress ni usuarios activos mensuales: son métricas de
facturación de la organización y Supabase no las expone actualmente mediante
endpoints públicos documentados de la Management API. Deben consultarse en
Usage dentro del panel de Supabase.
