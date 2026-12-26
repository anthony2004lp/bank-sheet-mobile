# Configuración y despliegue

## Windows PowerShell

```powershell
cd backend
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install --require-hashes -r requirements.txt
Copy-Item .env.example .env
.\.venv\Scripts\python.exe -c "import secrets; print(secrets.token_urlsafe(32))"
```

Guarda el valor generado en `APP_API_KEY` de `.env` y en un gestor privado. Evita compartir la salida. Configura solo una fuente de credenciales de Google. Para un procedimiento aprobado sobre una copia, usa `GOOGLE_CREDS_PATH` con un JSON privado o `GOOGLE_CREDS_JSON` con el JSON de servicio. Configura el ID, los nombres de hojas y un mapa sellado conforme al manual de mapeo. Usa una cuenta de servicio con acceso a los libros autorizados para ese entorno. Durante la fase inicial, deja los dos permisos de escritura en `false`.

Si PowerShell permite la activación, `.\.venv\Scripts\Activate.ps1` selecciona Python 3.12 para los comandos del manual de mapeo. También puedes invocar `.\.venv\Scripts\python.exe` directamente.

```powershell
.\.venv\Scripts\python.exe -m app.serve
```

Desde `mobile`, ejecuta `flutter pub get` y, durante la validación autorizada, `flutter run` con un dispositivo seleccionado. En el emulador Android, la URL local de depuración suele ser `http://10.0.2.2:8000`. Un teléfono físico en la LAN puede usar la IP privada del equipo y un firewall acotado al dispositivo o segmento de pruebas. La configuración de release exige HTTPS. Introduce la clave por la interfaz de Ajustes.

## Render

Después de la autorización de publicación y despliegue, conecta el repositorio al Blueprint o crea el servicio Docker con raíz `backend` y comprobación pública `/health`. El contenedor usa el puerto `PORT` y un trabajador. Configura en el panel `APP_API_KEY`, `SPREADSHEET_ID` y `GOOGLE_CREDS_JSON`. Agrega el mapa sellado a Secret Files con el nombre `mapping.local.json`, montado en `/etc/secrets/mapping.local.json`. Mantén los flags cerrados hasta la autorización separada para ese destino. Verifica disponibilidad del proceso y luego el estado de Sheets con la credencial. El plan gratuito puede suspender el servicio por inactividad y está sujeto a límites de Render. [Plan gratuito de Render](https://render.com/docs/free)

Rota la clave en el servidor, espera a que el cambio esté activo y reemplázala en Ajustes. Conserva la URL si el destino es el mismo. Una clave rotada conserva los pendientes.

## APK de distribución privada

En un directorio privado, crea un keystore de Android con el JDK 17 y respaldo seguro. Utiliza `keytool -genkeypair -v -keystore C:/ruta/privada/banksheetmobile.jks -alias banksheetmobile -keyalg RSA -keysize 2048 -validity 10000`. Completa una copia local de `mobile/android/key.properties.example` llamada `key.properties`. Conserva la llave y su contraseña para futuras actualizaciones.

```powershell
cd mobile
flutter pub get
flutter build apk --release
```

Una compilación firmada genera habitualmente `mobile/build/app/outputs/flutter-apk/app-release.apk`. Tras autorización, instala en un dispositivo de validación con `adb install -r build/app/outputs/flutter-apk/app-release.apk` y configura la URL pública y la clave desde la app. [Firma y distribución Android con Flutter](https://docs.flutter.dev/deployment/android)
