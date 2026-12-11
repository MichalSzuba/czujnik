# Czujnik drgań

Aplikacja Flutter do monitorowania modułów pomiarowych serwera `accel-server`.

## Uruchomienie

1. Połącz telefon z siecią Wi-Fi `accel-server` (`12345678`).
2. Zainstaluj APK z `build/app/outputs/flutter-apk/app-debug.apk`.
3. Otwórz aplikację. Jeśli Android zapyta o sieć lokalną, zaakceptuj dostęp.

Adres serwera jest ustawiony na `http://192.168.4.1`.

## Funkcje

- lista modułów i ich łączność,
- główne RMS w g,
- trend RMS zmieniający się tylko przy zmianie `frameId`,
- widmo FFT dla osi X/Y/Z,
- bateria, temperatura i diagnostyka,
- trwałe nazwy modułów przypisane do MAC.
