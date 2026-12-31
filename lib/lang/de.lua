-- German (Deutsch). Keys are the English text (lib/i18n.lua); "<context>|..." keys for
-- option / choice / menu / party rows. tests/i18n_coverage_unit_test.lua checks every
-- key is here. Wording and names follow the official German releases (Pokédex,
-- Pokéball, EP, Hydropi, Lavandia, Blütenburgwald, Baumhausen ...).
return {
  -- options: labels
  ["option|Language"] = "Sprache",
  ["option|Show Wild Mons"] = "Wilde Pokémon",
  ["option|Spawn Amount"] = "Anzahl",
  ["option|Flying Mons"] = "Flug-Pokémon",
  ["option|Water Life"] = "Wasserleben",
  ["option|Local Scenes"] = "Ortsszenen",
  ["option|Pokecology"] = "Pokecology",
  ["option|Safe Towns"] = "Sichere Städte",
  ["option|Sprite Style"] = "Sprite-Stil",
  ["option|Follower"] = "Begleiter",
  ["option|Lead Follows"] = "Spitze folgt",
  ["option|Battler: Pad"] = "Kämpfer: Pad",
  ["option|Battler: Key"] = "Kämpfer: Taste",
  ["option|Smooth Follow"] = "Weich folgen",
  ["option|Type Aura"] = "Typ-Aura",
  ["option|Fly Mount"] = "Flug-Reittier",
  ["option|Classic Enc"] = "Zufallskämpfe",
  ["option|Silhouette"] = "Silhouette",
  ["option|Species Sizes"] = "Größen",
  ["option|Portraits"] = "Porträts",
  ["option|Re-Extract PMD"] = "PMD neu bauen",

  -- options: choices
  ["choice|LOW"] = "NIEDRIG",
  ["choice|NORMAL"] = "NORMAL",
  ["choice|HIGH"] = "HOCH",
  ["choice|OFF"] = "AUS",
  ["choice|HGSS"] = "HGSS",
  ["choice|PMD"] = "PMD",
  ["choice|R"] = "R",
  ["choice|L"] = "L",
  ["choice|E (R)"] = "E (R)",
  ["choice|Q (L)"] = "Q (L)",
  ["choice|UNDISCOVERED"] = "UNENTDECKT",
  ["choice|ALL"] = "ALLE",
  ["toggle|ON"] = "AN",
  ["toggle|OFF"] = "AUS",

  -- options: descriptions
  ["The language of Vivid Worlds' own text: these options, your partner's words, its menus and the labels over it. The game's own text is not changed. Japanese is written in kana, like the original Japanese games."] =
    "Die Sprache der eigenen Texte von Vivid Worlds: diese Optionen, die Worte deines Partners, seine Menüs und die Schilder über ihm. Die Texte des Spiels selbst bleiben unverändert. Japanisch steht in Kana, wie in den japanischen Originalspielen.",
  ["Spawn visible wild Pokemon in eligible grass/water encounter areas. Off also stops Flying Mons and Water Life."] =
    "Zeigt wilde Pokémon sichtbar in den Gras- und Wassergebieten, in denen sie vorkommen. Aus stoppt auch Flug-Pokémon und Wasserleben.",
  ["Spawn visible wild Pokemon in eligible grass/water encounter areas. Off also stops Flying Mons, Water Life and Local Scenes."] =
    "Zeigt wilde Pokémon sichtbar in den Gras- und Wassergebieten, in denen sie vorkommen. Aus stoppt auch Flug-Pokémon, Wasserleben und Ortsszenen.",
  ["How many wild Pokemon are out at once, for grass and water each, growing with the size of the area. Low: about half (up to 4). Normal: up to 8. High: about one and a half times (up to 12)."] =
    "Wie viele wilde Pokémon gleichzeitig unterwegs sind, im Gras und im Wasser, je nach Größe des Gebiets. Niedrig: etwa die Hälfte (bis zu 4). Normal: bis zu 8. Hoch: etwa anderthalbmal so viele (bis zu 12).",
  ["Flying Pokemon in the sky: birds of the area pass overhead, and now and then one high up comes down into the field to be met; in towns they perch on trees, roofs and signposts (an aggressive one may swoop at you), and real sea birds dive for food, sometimes staying up on the water with their catch, both met at once; wild Flying-type Pokemon swoop down to land (and take off again) instead of rising out of the grass. Off: none of it, wild Pokemon all arrive the usual way."] =
    "Fliegende Pokémon am Himmel: Vögel der Gegend ziehen vorbei, und ab und zu kommt einer von hoch oben herunter, dem du begegnen kannst; in Städten sitzen sie auf Bäumen, Dächern und Schildern (ein angriffslustiger stürzt sich vielleicht auf dich), und echte Seevögel tauchen nach Futter und bleiben manchmal mit ihrem Fang auf dem Wasser, beide zugleich zu treffen; wilde Pokémon vom Typ Flug landen aus der Luft (und fliegen wieder auf), statt aus dem Gras aufzutauchen. Aus: nichts davon.",
  ["Life in the water, just for the scenery: small fish of the area (Magikarp, Goldeen, Luvdisc ...) leap out of the water and splash back in, and Wailmer and Wailord surface for a while, blowing a spray, before sinking back under. Out at sea, Finizen porpoise by now and then (once in a while a whole pod comes up to play). Diving, fish swim by under the sea as dark shadows trailing bubbles. Never battled."] =
    "Leben im Wasser, nur zur Kulisse: kleine Fische der Gegend (Karpador, Goldini, Liebiskus ...) springen aus dem Wasser und platschen zurück, und Wailmer und Wailord tauchen eine Weile auf und blasen eine Fontäne, bevor sie wieder abtauchen. Auf dem Meer springt ab und zu ein Normifin (manchmal kommt eine ganze Schule zum Spielen). Beim Tauchen ziehen Fische als dunkle Schatten mit Blasen vorbei. Kein Kampf.",
  ["Little moments in a few special places: ghosts drift through Lavender Town, bug Pokemon dangle from the trees of Petalburg Woods where Slakoth naps and Vigoroth dances on the treetops, and a great Tropius rises out of Fortree's trees. Just for the scenery."] =
    "Kleine Momente an besonderen Orten: Geister schweben durch Lavandia, Käfer-Pokémon hängen von den Bäumen im Blütenburgwald, wo Bummelz ein Nickerchen macht und Muntier auf den Baumkronen tanzt, und ein großes Tropius steigt aus den Bäumen von Baumhausen. Nur zur Kulisse.",
  ["Run or bike close to wild Pokemon and they react: weaker ones than your lead Pokemon are startled and run off (small birds fly away), stronger ones get angry and chase you (catching you starts the battle). Walking past disturbs only the skittish (they run) and the territorial (they charge). They also live like their kind: packs and schools keep together, fish leap out of the water, whales blow spouts, sea birds dive for fish, some sleep by night (or by day) and diggers burrow. Off: they just wander on their own."] =
    "Renne oder fahre nah an wilden Pokémon vorbei, und sie reagieren: schwächere als dein erstes Pokémon erschrecken und laufen weg (kleine Vögel fliegen davon), stärkere werden wütend und jagen dich (holen sie dich ein, beginnt der Kampf). Wer geht, stört nur die Scheuen (sie fliehen) und die Revierhüter (sie greifen an). Außerdem leben sie wie ihre Art: Rudel und Schwärme bleiben zusammen, Fische springen aus dem Wasser, Wale blasen Fontänen, Seevögel tauchen nach Fischen, manche schlafen nachts (oder tagsüber) und Gräber buddeln sich ein. Aus: sie streifen nur allein umher.",
  ["In towns and cities nothing comes at you: a bird perched in town never swoops down at you, and wild Pokemon there never charge (skittish ones still run off). Walking into one yourself still starts a battle. Off: a town's aggressive birds may swoop at you and territorial Pokemon may charge, as on routes."] =
    "In Orten und Städten greift dich nichts an: ein Vogel auf einem Dach stürzt sich nie auf dich, und wilde Pokémon dort jagen dich nie (scheue laufen weiter davon). Läufst du selbst in eines hinein, beginnt wie immer ein Kampf. Aus: angriffslustige Vögel in Orten können sich auf dich stürzen und revierbewusste Pokémon dich jagen, wie auf Routen.",
  ["Overworld sprite style for wild Pokemon and your follower. HGSS / PokeMMO draws each species at its own native size (\"True Size\"), anchored at its feet -- a Snorlax is drawn much bigger than a Rattata."] =
    "Sprite-Stil für wilde Pokémon und deinen Begleiter. HGSS / PokeMMO zeichnet jede Art in ihrer echten Größe, an den Füßen verankert: ein Relaxo ist viel größer als ein Rattfratz.",
  ["PMDCollab uses the PMD Explorers-style sprites with fully animated walking and idle loops (species without PMD art fall back to HGSS / PokeMMO)."] =
    "PMDCollab nutzt Sprites im Stil von Mystery Dungeon, mit voll animiertem Laufen und Stehen (Arten ohne PMD-Grafik nutzen HGSS / PokeMMO).",
  ["Builds the Mystery Dungeon sprites and portraits from your imported Explorers of Sky ROM again, from scratch, with the progress bar in the top right corner. Only needed if some of them look wrong or are missing. It turns itself back OFF when it is done."] =
    "Baut die Mystery-Dungeon-Sprites und -Porträts aus deinem importierten Explorers-of-Sky-ROM noch einmal ganz neu, mit dem Fortschrittsbalken oben rechts. Nur nötig, wenn manche falsch aussehen oder fehlen. Stellt sich danach von selbst wieder auf AUS.",
  ["Your partner Pokemon walks behind you. Off: it stays in its Poke Ball (its Battle and Forage jobs and Pet / Play / Talk wait until it is out again)."] =
    "Dein Partner-Pokémon läuft hinter dir her. Aus: es bleibt in seinem Pokéball (Kämpfen und Suchen sowie Streicheln / Spielen / Reden warten, bis es wieder draußen ist).",
  ["Moving a Pokemon to the front of your party makes it your partner. Off: your partner stays until you pick another one in the party menu."] =
    "Ein Pokémon an die Spitze deines Teams zu setzen macht es zu deinem Partner. Aus: dein Partner bleibt, bis du im Team-Menü einen anderen wählst.",
  ["A controller shoulder button that switches your partner between Battle and Follow while you walk around -- you call it out like a trainer in battle ('Go! Mudkip!', 'Come back, Mudkip!'). In FireRed / LeafGreen that button then no longer opens Help in the overworld; the other shoulder still does."] =
    "Eine Schultertaste des Controllers, die deinen Partner beim Laufen zwischen Kämpfen und Folgen wechselt: du rufst ihn wie ein Trainer im Kampf ('Los, Hydropi!', 'Zurück, Hydropi!'). In Feuerrot / Blattgrün öffnet diese Taste dann außerhalb von Kämpfen keine Hilfe mehr; die andere schon.",
  ["The keyboard key that switches your partner between Battle and Follow while you walk around. E and Q are the game's R and L buttons (in FireRed / LeafGreen that one then no longer opens Help in the overworld); R is a free key."] =
    "Die Taste, die deinen Partner beim Laufen zwischen Kämpfen und Folgen wechselt. E und Q sind die R- und L-Tasten des Spiels (in Feuerrot / Blattgrün öffnet diese Taste dann außerhalb von Kämpfen keine Hilfe mehr); R ist eine freie Taste.",
  ["Your partner is always spaced out behind you by its size. On: it glides round when you turn. Off: it snaps straight to its place behind you, step for step like the original games."] =
    "Dein Partner hält immer einen Abstand hinter dir, passend zu seiner Größe. An: er gleitet in Kurven sanft herum. Aus: er springt direkt an seinen Platz hinter dir, Schritt für Schritt wie in den Originalspielen.",
  ["Now and then your partner gives off a little puff of its type: embers from a Fire type, droplets from a Water type, leaves, sparks, snow, wisps ... Off: only while you Pet, Play or Talk with it."] =
    "Ab und zu gibt dein Partner einen kleinen Hauch seines Typs ab: Funken bei Typ Feuer, Tropfen bei Typ Wasser, Blätter, Blitze, Schnee, Irrlichter ... Aus: nur beim Streicheln, Spielen oder Reden.",
  ["When you Fly, the Pokemon that knows Fly carries you instead of the plain bird. Off: the original bird."] =
    "Wenn du fliegst, trägt dich das Pokémon, das Fliegen kann, statt des einfachen Vogels. Aus: der originale Vogel.",
  ["Classic Encounters: the original step-based random encounters in grass and water (Surf). Visible wild Pokemon stay active either way. Fishing and Rock Smash are unaffected."] =
    "Zufallskämpfe: die originalen zufälligen Begegnungen beim Laufen im Gras und beim Surfen. Sichtbare wilde Pokémon bleiben so oder so aktiv. Angeln und Zertrümmerer sind nicht betroffen.",
  ["Off keeps normal colours. Undiscovered silhouettes species not yet caught in your Pokedex. All silhouettes every visible wild Pokemon."] =
    "Aus: normale Farben. Unentdeckt: Arten, die du im Pokédex noch nicht gefangen hast, als Silhouette. Alle: jedes sichtbare wilde Pokémon als Silhouette.",
  ["Draw each species at its own size next to you, in either sprite style: small ones knee-high, giants towering over you. Needs the WoobleView mod (with its Field HD option on), or High Res Models in HeartGold and SoulSilver; without it every species is drawn at its sheet's size."] =
    "Zeichnet jede Art neben dir in ihrer eigenen Größe, in beiden Stilen: kleine reichen bis zum Knie, Riesen überragen dich. Braucht die Mod WoobleView (mit eingeschalteter Field HD-Option), in HeartGold und SoulSilver High Res Models; ohne sie wird jede Art in der Größe ihres Bildes gezeichnet.",
  ["Your partner's PMDCollab portrait above its messages when you Pet, Play or Talk with it. Off: the messages show without it."] =
    "Das PMDCollab-Porträt deines Partners über seinen Nachrichten beim Streicheln, Spielen oder Reden. Aus: die Nachrichten erscheinen ohne Porträt.",

  -- the partner's menu
  ["menu|Interact"] = "Interagieren",
  ["menu|Role"] = "Rolle",
  ["menu|Recall"] = "Zurückrufen",
  ["menu|Cancel"] = "Abbrechen",
  ["menu|Pet"] = "Streicheln",
  ["menu|Play"] = "Spielen",
  ["menu|Talk"] = "Reden",
  ["menu|Back"] = "Zurück",
  ["menu|Follow"] = "Folgen",
  ["menu|Forage"] = "Suchen",
  ["menu|Fight"] = "Kämpfen",
  ["menu|Evolve"] = "Entwickeln",
  ["menu|Learn Move"] = "Attacke lernen",

  -- the party menu (80 px box; ROLE leaves room for its arrow)
  ["party|ROLE"] = "ROLLE",
  ["party|BACK"] = "ZURÜCK",
  ["party|FOLLOW"] = "FOLGEN",
  ["party|FORAGE"] = "SUCHEN",
  ["party|FIGHT"] = "KÄMPFEN",

  -- messages and labels
  ["%s returned to you."] = "%s ist zu dir zurückgekehrt.",
  ["%s will follow you."] = "%s folgt dir.",
  ["%s will battle wild Pokemon for you."] = "%s kämpft für dich gegen wilde Pokémon.",
  ["%s will forage for items."] = "%s sucht nach Items.",
  ["%s can't do that right now."] = "%s kann das gerade nicht.",
  ["%s has nothing to do right now."] = "%s hat gerade nichts zu tun.",
  ["%s is already doing that."] = "%s macht das schon.",
  ["Nothing happened."] = "Nichts ist passiert.",
  ["Found %s!"] = "%s gefunden!",
  ["Feels better!"] = "Schon besser!",
  ["Two POKéMON are out! There's no clear shot!"] = "Zwei POKéMON sind da! Kein freier Wurf!",
  ["A wild %s group appeared!"] = "Eine wilde %s-Gruppe erscheint!",
  ["%s's group cheers it on!"] = "Die Gruppe von %s feuert es an!",
  ["%s's power rose!"] = "Die Kraft von %s steigt!",
  ["an item"] = "ein Item",
  ["+%d EXP"] = "+%d EP",
  ["Lv.%d!"] = "Lv.%d!",
  ["%s Lv.%d!"] = "%s Lv.%d!",
  ["New move ready!"] = "Neue Attacke!",
  ["Ready to evolve!"] = "Bereit zur Entwicklung!",
  ["POKeMON"] = "POKéMON",

  -- the partner's words (two lines at most; {name} is its name)
  ["{name} can barely keep\nits eyes open..."] = "{name} kann kaum noch\ndie Augen offen halten ...",
  ["{name} is in a bad way\nand looks close to tears."] = "{name} geht es schlecht,\nes ist den Tränen nahe.",
  ["{name} is hurting badly.\nIt needs help soon!"] = "{name} hat starke Schmerzen.\nEs braucht bald Hilfe!",
  ["{name} is poisoned and\nlooks miserable."] = "{name} ist vergiftet\nund sieht elend aus.",
  ["{name} winces. The poison\nis really bothering it."] = "{name} zuckt zusammen.\nDas Gift setzt ihm zu.",
  ["{name} is burned and\nyelping in pain!"] = "{name} hat Verbrennungen\nund jault vor Schmerz!",
  ["{name} is scorched and\ncan't settle down."] = "{name} ist versengt\nund kommt nicht zur Ruhe.",
  ["{name} is paralyzed and\ncan hardly move."] = "{name} ist paralysiert\nund kann sich kaum rühren.",
  ["{name} twitches. Its body\nwon't listen to it."] = "{name} zuckt. Sein Körper\ngehorcht ihm nicht.",
  ["{name} is frozen stiff\nand shivering."] = "{name} ist steif gefroren\nund zittert.",
  ["{name} is encased in ice\nand looks stunned."] = "{name} steckt im Eis\nund wirkt benommen.",
  ["{name} is half asleep\nand swaying a little."] = "{name} ist im Halbschlaf\nund schwankt ein wenig.",
  ["{name} can barely stay\nawake right now."] = "{name} kann sich gerade\nkaum wach halten.",
  ["{name} is hurt and\nlooks uneasy."] = "{name} ist verletzt\nund wirkt unruhig.",
  ["{name} is limping and\nwinces when it moves."] = "{name} humpelt und zuckt\nbei jeder Bewegung.",
  ["{name} looks a bit\nworried about its wounds."] = "{name} sorgt sich etwas\num seine Wunden.",
  ["{name} is a little banged\nup and keeping close."] = "{name} ist etwas lädiert\nund bleibt dicht bei dir.",
  ["{name} glares at you.\nIt doesn't trust you yet."] = "{name} funkelt dich an.\nEs traut dir noch nicht.",
  ["{name} snorts and looks\nreally annoyed."] = "{name} schnaubt und wirkt\nrichtig genervt.",
  ["{name} looks down and\nkeeps its distance."] = "{name} schaut zu Boden\nund hält Abstand.",
  ["{name} sighs. It seems\na little lonely."] = "{name} seufzt. Es wirkt\nein wenig einsam.",
  ["{name} looks up at you\ncalmly."] = "{name} schaut ruhig\nzu dir auf.",
  ["{name} is watching you,\nwaiting to see what's next."] = "{name} beobachtet dich\nund wartet, was kommt.",
  ["{name} seems to be in\ngood spirits!"] = "{name} scheint\nguter Laune zu sein!",
  ["{name} wags along happily,\nglad you're here."] = "{name} ist ganz fröhlich,\nfroh, dass du da bist.",
  ["{name} is happy, though\na little sore."] = "{name} ist fröhlich,\naber etwas wund.",
  ["{name} smiles, but it's\nfavouring a sore spot."] = "{name} lächelt, schont aber\neine wunde Stelle.",
  ["{name} is overjoyed to\nsee you!"] = "{name} freut sich riesig,\ndich zu sehen!",
  ["{name} is beaming with\njoy!"] = "{name} strahlt\nvor Freude!",
  ["{name} is brimming with\nenergy and bonds!"] = "{name} sprüht vor\nEnergie und Zuneigung!",
  ["{name} is full of life.\nIt loves you dearly!"] = "{name} ist voller Leben.\nEs hat dich sehr lieb!",
  ["{name} is hunched over.\nIt's a bit cramped here."] = "{name} ist ganz geduckt.\nHier ist es etwas eng.",
  ["{name} shuffles about.\nThis spot is too tight!"] = "{name} rutscht hin und her.\nHier ist es zu eng!",
  ["{name} eyes the roof.\nIt wants more room."] = "{name} beäugt das Dach.\nEs will mehr Platz.",
  ["{name} nudges you.\nIt'd like to move on."] = "{name} stupst dich an.\nEs will weiter.",
  ["You pet {name}.\nIt leans into your hand!"] = "Du streichelst {name}.\nEs schmiegt sich an!",
  ["You stroke {name}.\nIt closes its eyes happily."] = "Du streichelst {name}.\nEs schließt glücklich die Augen.",
  ["You played with {name}!\nIt's having a blast!"] = "Du spielst mit {name}!\nEs hat riesigen Spaß!",
  ["You and {name} romp\naround together!"] = "Du und {name} tollt\nzusammen herum!",
  ["You talked with {name}.\nIt listens closely."] = "Du redest mit {name}.\nEs hört genau zu.",
  ["You chat with {name}.\nIt seems to understand."] = "Du plauderst mit {name}.\nEs scheint zu verstehen.",
  ["You gently pet {name}.\nIt takes comfort in it."] = "Du streichelst {name} sanft.\nDas tröstet es.",
  ["{name} tries to play,\nbut it's hurting."] = "{name} will spielen,\naber es hat Schmerzen.",
  ["You talk softly to\n{name}. It listens."] = "Du sprichst leise mit\n{name}. Es hört zu.",
  ["{name} is hurt and\ncan't play."] = "{name} ist verletzt\nund kann nicht spielen.",
  ["{name} is sick and\ncan't play."] = "{name} ist krank\nund kann nicht spielen.",
  ["{name} is paralyzed and\ncan't play."] = "{name} ist paralysiert\nund kann nicht spielen.",
  ["{name} is too cold and\ncan't play."] = "{name} ist zu kalt\nzum Spielen.",
  ["{name} is burning and\ncan't play."] = "{name} brennt\nund kann nicht spielen.",
  ["{name} is asleep and\ncan't play."] = "{name} schläft\nund kann nicht spielen.",
  ["{name} feels better now!"] = "{name} geht es jetzt besser!",
  ["{name} is wary of\nyou..."] = "{name} ist misstrauisch\ndir gegenüber ...",
  ["{name} is curious\nabout you!"] = "{name} ist neugierig\nauf dich!",
  ["{name} is starting\nto like you!"] = "{name} fängt an,\ndich zu mögen!",
  ["{name} trusts you!"] = "{name} vertraut dir!",
  ["{name} really likes\nyou!"] = "{name} mag dich\nwirklich gern!",
  ["{name} loves you!"] = "{name} liebt dich!",
  ["{name} is already as\nhappy as can be!"] = "{name} könnte gar nicht\nglücklicher sein!",
  ["{name} couldn't possibly\nbe any fonder of you!"] = "{name} könnte dich gar\nnicht mehr lieb haben!",
  ["{name} isn't in the\nmood right now."] = "{name} ist gerade\nnicht in Stimmung.",
  ["{name} looks away.\nGive it a moment."] = "{name} schaut weg.\nGib ihm einen Moment.",
  ["{name} has had plenty of\nattention for now."] = "{name} hatte erst mal\ngenug Aufmerksamkeit.",
  ["{name} seems worn out\nfrom all the fuss."] = "{name} wirkt erschöpft\nvon dem ganzen Trubel.",
  ["{name} is fed up!\nIt turns its back on you."] = "{name} hat genug!\nEs dreht dir den Rücken zu.",
  ["{name} wants some space.\nTry again later."] = "{name} braucht Abstand.\nVersuch es später noch mal.",
  ["{name} ignores you.\nIt needs some time alone."] = "{name} ignoriert dich.\nEs will allein sein.",

  -- the trainer call-outs (one "|" break each, %s = the partner's name)
  -- the official PMD art (lib/pmd_rip_hud.lua, lib/pmd_notice.lua)
  ["PMD sprites %d%%"] = "PMD-Sprites %d %%",
  ["Vivid Worlds: some PMD sprites now\nneed your own Explorers of Sky ROM."] = "Vivid Worlds: Einige PMD-Sprites\nbrauchen dein Explorers-of-Sky-ROM.",
  ["Import it in the launcher: select\nVivid Worlds, then Imported files."] = "Importiere es im Launcher: Vivid\nWorlds wählen, dann Imported files.",
  ["Until then, those POKéMON use HGSS\nart. Switch to HGSS sprites only?"] = "Bis dahin zeigen diese Pokémon HGSS-\nGrafik. Nur HGSS-Sprites nutzen?",
  ["Vivid Worlds: the ROM you imported\nis encrypted and cannot be read."] = "Vivid Worlds: Dein importiertes ROM\nist verschlüsselt und unlesbar.",
  ["PMD sprites need a decrypted .nds:\nreplace it under Imported files."] = "Nötig ist ein entschlüsseltes .nds:\nersetze es unter Imported files.",
  ["Vivid Worlds: the file you imported\nis not an Explorers of Sky ROM."] = "Vivid Worlds: Die importierte Datei\nist kein Explorers-of-Sky-ROM.",
  ["Import a USA or European .nds copy\nunder Imported files (not a .zip)."] = "Importiere ein US- oder EU-.nds\nunter Imported files (kein .zip).",
  ["Vivid Worlds: building the PMD\nsprites from your ROM stopped."] = "Vivid Worlds: Das Erstellen der PMD-\nSprites aus deinem ROM brach ab.",
  ["It carries on where it left off\nthe next time you start the game."] = "Beim nächsten Spielstart geht es\ndort weiter, wo es aufhörte.",
  ["notice|KEEP PMD"] = "PMD BEHALTEN",
  ["notice|HGSS ONLY"] = "NUR HGSS",
  ["list:send"] = {
    "Los,|%s!", "Schnapp sie dir,|%s!", "Zeig, was du|drauf hast!", "Auf geht's,|%s!",
    "Gib alles,|%s!", "Du bist dran,|%s!", "Vorwärts,|%s!", "Dein Auftritt,|%s!",
    "Mach sie fertig,|%s!", "Volle Kraft,|%s!",
  },
  ["list:recall"] = {
    "Das reicht,|%s!", "Zurück,|%s!", "%s, gut gemacht!|Zurück!", "Prima,|%s!",
    "Ruh dich aus,|%s!", "%s, okay!|Zurück!", "Zu mir,|%s!", "Gut gemacht,|%s!",
    "Genug jetzt,|%s!", "Super!|Zurück, %s!",
  },

  -- Phenomena (lib/phenomena.lua)
  ["option|Phenomena"] = "Phänomene",
  ["Now and then as you walk, grass shakes, a dust cloud rises in a cave, water ripples or a flying Pokemon's shadow passes over. Step on it for a rare Pokemon from any generation, or an item: Gems and evolution stones in dust clouds, Feathers in shadows, sea treasures in rippling water. Appears after your first Badge; Repel does not stop it."] =
    "Ab und zu raschelt beim Gehen das Gras, in Höhlen steigt eine Staubwolke auf, Wasser kräuselt sich oder der Schatten eines fliegenden Pokémon zieht vorbei. Tritt darauf für ein seltenes Pokémon aus allen Generationen oder ein Item: Juwelen und Entwicklungssteine in Staubwolken, Federn in Schatten, Meeresschätze im kräuselnden Wasser. Erst ab dem ersten Orden; Schutz hält es nicht auf.",
  ["You found one %s!"] = "Du findest: %s!",
  ["There was one %s, but your BAG is full."] = "Da war %s, aber der BEUTEL ist voll.",
}
