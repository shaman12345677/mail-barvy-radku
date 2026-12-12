# Mail barvy řádku

Aplikace v řádku nabídek podbarví zprávu v Mailu podle barvy vlajky. Po sundání vlajky barvu smaže.

Vybranou zprávu kontroluje každé 2 sekundy, celou příchozí poštu jednou za minutu. Mail kvůli tomu nespouští.

## Instalace na jiném Macu

1. Stáhni notarizované `Mail-barvy-radku.dmg` z [GitHub Releases](https://github.com/shaman12345677/mail-barvy-radku/releases) (nebo z `dist/` po lokálním buildu).
2. Otevři obraz a přetáhni aplikaci do složky Aplikace.
3. Spusť ji. V řádku nabídek se objeví vlajka.
4. Povol jí ovládat Mail, až se na to macOS zeptá.

Soubor `instaluj.command` je **zastaralý** (ad-hoc podpis) a ve výchozím stavu se nespustí — používej DMG.

Aplikace se sama spustí, když otevřeš Mail, a skončí, když Mail zavřeš. V nabídce vlajky jde ikonu v horní liště schovat, hlídání pozastavit a aplikaci ukončit. Schovanou ikonu zapneš tak, že aplikaci otevřeš znovu.

Jednou po startu a pak každý den se podívá na veřejné vydání [shaman12345677/mail-barvy-radku](https://github.com/shaman12345677/mail-barvy-radku). Když je na GitHubu novější verze, stáhne soubor `*-mac.zip` jen z důvěryhodných GitHub hostitelů, ověří codesign / Team ID / Gatekeeper a teprve pak se nahradí a znovu spustí. V nabídce je nainstalovaná verze, přepínač automatických aktualizací a položka Zkontrolovat aktualizace.

Vyžaduje macOS 13 nebo novější.
