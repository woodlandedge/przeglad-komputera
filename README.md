# Przegląd komputera

[![testy](https://github.com/woodlandedge/przeglad-komputera/actions/workflows/testy.yml/badge.svg)](https://github.com/woodlandedge/przeglad-komputera/actions/workflows/testy.yml)

Skrypt PowerShell, który w kilkanaście sekund sprawdza podstawy bezpieczeństwa komputera z Windows i zapisuje raport zrozumiały dla właściciela małej firmy, a nie tylko dla informatyka.

**Tylko czyta.** Niczego nie zmienia, nie instaluje i niczego nie wysyła przez internet.

![Przykładowy raport dla wymyślonej firmy](przyklad/raport.png)

## Jak uruchomić

1. Pobierz repozytorium (**Code > Download ZIP**) i rozpakuj.
2. Kliknij dwukrotnie `Uruchom-przeglad.cmd`. Raport otworzy się w przeglądarce, a jego kopia zostanie w folderze `raporty`.

Z wiersza poleceń można podać nazwę firmy:

```powershell
powershell -ExecutionPolicy Bypass -File .\Przeglad-Komputera.ps1 -Company "Stolarnia"
```

| Parametr | Co robi |
|---|---|
| `-Company` | nazwa firmy w nagłówku raportu |
| `-OutputPath` | folder na raporty (domyślnie `raporty` obok skryptu) |
| `-NoOpen` | nie otwiera raportu po zakończeniu |
| `-Json` | zapisuje też wyniki w pliku JSON |

Wymagania: Windows 10 lub 11 i wbudowany Windows PowerShell 5.1. Działa także w PowerShell 7. Zwykłe konto wystarczy.

## Co sprawdza

| Obszar | Kiedy zgłasza uwagę |
|---|---|
| System | wersja Windows nie dostaje już aktualizacji albo przestanie w ciągu 90 dni |
| Aktualizacje | ostatnia jest starsza niż 45 dni albo komputer czeka na ponowne uruchomienie |
| Miejsce na dysku | zostało mniej niż 15% i mniej niż 50 GB |
| Stan dysku | dysk sam zgłasza problem albo w dzienniku są błędy odczytu |
| Szyfrowanie | dysk systemowy nie jest zaszyfrowany |
| Antywirus | żaden nie działa albo ma stare bazy |
| Zapora | jest wyłączona dla którejś sieci |
| Konta | codzienna praca na koncie administratora, więcej niż trzech administratorów |
| Dostęp z sieci | włączony zdalny pulpit albo stare udostępnianie plików (SMB 1) |
| Stabilność | co najmniej trzy nagłe wyłączenia w ostatnich 30 dniach |

**Kopii zapasowych skrypt nie potwierdza.** Pokazuje tylko, jaki program do kopii widzi. To, czy kopia działa, sprawdzi się jedynie przez próbne odzyskanie pliku, więc raport zawsze o tym przypomina.

Jeśli czegoś nie da się odczytać, raport mówi o tym wprost, zamiast pokazywać, że wszystko jest dobrze.

## Zanim uruchomisz u kogoś

- Zapytaj właściciela o zgodę.
- Raport zawiera nazwę komputera i nazwy kont. Traktuj go jak dokument firmowy.
- To szybki przegląd, a nie audyt bezpieczeństwa.

## Jak to jest zbudowane

Odczyt ustawień (`Get-...`) jest oddzielony od oceny (`Test-...`). Ocena dostaje gotowe dane i nie dotyka systemu, dlatego można ją testować na przypadkach, których nie mam pod ręką: na umierającym dysku albo na Windows w ostatnim dniu wsparcia.

Przy każdej zmianie GitHub Actions uruchamia na prawdziwym Windowsie analizę kodu, testy i cały przegląd, osobno w Windows PowerShell 5.1 i w PowerShell 7.

Terminy wsparcia Windows pochodzą z [Microsoft Learn](https://learn.microsoft.com/en-us/windows/release-health/windows11-release-information), stan na 25.12.2026.

## In English

A read-only PowerShell script that checks the basics of a Windows PC (support status, updates, disks, encryption, antivirus, firewall, accounts, remote access) and writes a plain-language HTML report in Polish for small business owners. It changes nothing and sends nothing.

## Autor

Dawid Szempruch, [Woodland Edge](https://woodlandedge.pl): wsparcie IT dla małych firm na Dolnym Śląsku. Licencja [MIT](LICENSE).
