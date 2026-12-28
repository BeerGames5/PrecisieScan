# PrecisieScan

## App bouwen

1. Maak op github.com een account en een nieuwe repository. Openbaar is het eenvoudigst: dan zijn de bouwminuten gratis. Je scans komen nooit in deze repository.
2. Pak de zip uit. Kies in de repository "uploading an existing file" en sleep de inhoud van de map PrecisieScan erin, dus niet de map zelf. De map `.github` moet mee.
3. Klik op "Commit changes". Het bouwen start vanzelf onder het tabblad Actions.
4. Open de voltooide run en download `PrecisieScan-ipa`. Pak die zip uit, daarin zit `PrecisieScan.ipa`.
5. Is de run rood? Open hem en kopieer de regels met `error:`.

## App installeren

1. Installeer Sideloadly van sideloadly.io en volg de aanwijzingen daar voor iTunes en iCloud.
2. Sluit de iPhone aan, open `PrecisieScan.ipa` in Sideloadly en log in met een apart Apple-account.
3. Zet op de iPhone de ontwikkelaarsmodus aan via Instellingen, Privacy en beveiliging.
4. Vertrouw het account via Instellingen, Algemeen, VPN en apparaatbeheer.
5. Installeer binnen 7 dagen opnieuw met hetzelfde account. Verwijder de app niet, want dan verdwijnen je scans.

## Een precisiescan maken

1. Zet het object op een ondergrond met veel patroon, zoals een krant, en leg er een liniaal naast.
2. Gebruik veel zacht licht van meerdere kanten. Vermijd flits en harde schaduwen.
3. Tik op het object om scherp te stellen en start de ronde.
4. Beweeg een klein stukje, sta stil, wacht op de foto en ga verder. Houd steeds dezelfde afstand.
5. Maak minstens drie rondes: laag, op ooghoogte en schuin van boven. Draai het object daarna om voor de onderkant.
6. Meer rondes later toevoegen kan via "Extra ronde scannen", zolang object en licht hetzelfde zijn.

Bij omdraaien moet de achtergrond egaal zijn of later worden weggemaskeerd. Glanzend, doorzichtig of egaal materiaal heeft matterende scanspray nodig.

## Scannen met een draaiplateau

1. Print `Printen/draaivel.pdf` op 100% op mat papier, knip de cirkel uit en leg hem in het midden van het plateau. Plak hem vast.
2. Zet de iPhone op een statief, schuin van boven, met een egale achtergrond.
3. Kies in de instellingen "Draaiplateau" en "Met de hand, begeleid".
4. Zet het object in het midden. De app toont hoeveel codes zichtbaar zijn, minstens 2 is nodig.
5. Start de ronde en volg de aanwijzingen: verder, stop of iets terug. Na elke foto draai je weer.
6. Zet het statief op een andere hoogte voor de volgende ronde.

Bij een heel lage camera zijn de codes slecht leesbaar. Kies dan "Met de hand, op tijd".

## Model maken op Windows

1. Installeer RealityScan via de Epic Games Launcher en open het één keer om in te loggen.
2. Kopieer de scanmap met de kabel, via bestandsdeling in Apple Devices of iTunes.
3. Sleep de scanmap op `Windows/maak_model.bat`.
4. Het model komt in de map `resultaat`. Stel in RealityScan de schaal in met twee punten op de liniaal en exporteer opnieuw voor echte maten.
