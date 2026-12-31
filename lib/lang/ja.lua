-- Japanese (にほんご). Kana only: the Gen 3 cart's Japanese font has no kanji, so this is
-- written the way the original Japanese releases were -- hiragana and katakana, a space
-- between phrases (the font has no 、), full-width ！？。 and ‥ for an ellipsis.
-- Keys are the English text (lib/i18n.lua); "<context>|..." keys for option / choice /
-- menu / party rows. tests/i18n_coverage_unit_test.lua checks every key is here.
return {
  -- options: labels
  ["option|Language"] = "げんご",
  ["option|Show Wild Mons"] = "やせいを みせる",
  ["option|Spawn Amount"] = "でる かず",
  ["option|Flying Mons"] = "とぶ ポケモン",
  ["option|Water Life"] = "みずの いきもの",
  ["option|Local Scenes"] = "ばしょの けしき",
  ["option|Pokecology"] = "ポケコロジー",
  ["option|Safe Towns"] = "あんぜんな まち",
  ["option|Sprite Style"] = "スプライト",
  ["option|Follower"] = "つれあるき",
  ["option|Lead Follows"] = "あいぼうこうたい",
  ["option|Battler: Pad"] = "バトラー：パッド",
  ["option|Battler: Key"] = "バトラー：キー",
  ["option|Smooth Follow"] = "なめらか いどう",
  ["option|Type Aura"] = "タイプ オーラ",
  ["option|Fly Mount"] = "そらを とぶ",
  ["option|Classic Enc"] = "ランダム バトル",
  ["option|Silhouette"] = "シルエット",
  ["option|Species Sizes"] = "おおきさ",
  ["option|Portraits"] = "ポートレート",
  ["option|Re-Extract PMD"] = "PMDさいこうちく",

  -- options: choices
  ["choice|LOW"] = "すくない",
  ["choice|NORMAL"] = "ふつう",
  ["choice|HIGH"] = "おおい",
  ["choice|OFF"] = "オフ",
  ["choice|HGSS"] = "HGSS",
  ["choice|PMD"] = "PMD",
  ["choice|R"] = "R",
  ["choice|L"] = "L",
  ["choice|E (R)"] = "E (R)",
  ["choice|Q (L)"] = "Q (L)",
  ["choice|UNDISCOVERED"] = "みはっけん",
  ["choice|ALL"] = "すべて",
  ["toggle|ON"] = "オン",
  ["toggle|OFF"] = "オフ",

  -- options: descriptions
  ["The language of Vivid Worlds' own text: these options, your partner's words, its menus and the labels over it. The game's own text is not changed. Japanese is written in kana, like the original Japanese games."] =
    "Vivid Worlds の テキストの げんご： この オプション パートナーの ことば メニュー そして うえに でる ラベル。 ゲームの テキストは かわりません。 にほんごは むかしの にほんの ゲームと おなじく かなで かかれます。",
  ["Spawn visible wild Pokemon in eligible grass/water encounter areas. Off also stops Flying Mons and Water Life."] =
    "やせいの ポケモンが でる くさむらや みずの うえに その すがたを みせます。 オフに すると とぶ ポケモン みずの いきものも とまります。",
  ["Spawn visible wild Pokemon in eligible grass/water encounter areas. Off also stops Flying Mons, Water Life and Local Scenes."] =
    "やせいの ポケモンが でる くさむらや みずの うえに その すがたを みせます。 オフに すると とぶ ポケモン みずの いきもの ばしょの けしきも とまります。",
  ["How many wild Pokemon are out at once, for grass and water each, growing with the size of the area. Low: about half (up to 4). Normal: up to 8. High: about one and a half times (up to 12)."] =
    "いちどに でている やせいの ポケモンの かず。 くさむらと みず それぞれ ばしょの ひろさで ふえます。 すくない： やく はんぶん(4ひきまで)。 ふつう： 8ひきまで。 おおい： やく 1.5ばい(12ひきまで)。",
  ["Flying Pokemon in the sky: birds of the area pass overhead, and now and then one high up comes down into the field to be met; in towns they perch on trees, roofs and signposts (an aggressive one may swoop at you), and real sea birds dive for food, sometimes staying up on the water with their catch, both met at once; wild Flying-type Pokemon swoop down to land (and take off again) instead of rising out of the grass. Off: none of it, wild Pokemon all arrive the usual way."] =
    "そらを とぶ ポケモン： その ばしょの とりポケモンが あたまの うえを とび ときどき たかい ところの 1ぴきが おりてきて であえます。 まちでは き や やね や かんばんに とまり きの あらい ポケモンは おそってくる ことも。 うみどりは えさを とりに もぐり ときどき えものと いっしょに みずに のこって 2ひき いっしょに たたかえます。 ひこうタイプの やせいの ポケモンは くさむらから でるかわりに そらから まいおります。 オフ： なし。",
  ["Life in the water, just for the scenery: small fish of the area (Magikarp, Goldeen, Luvdisc ...) leap out of the water and splash back in, and Wailmer and Wailord surface for a while, blowing a spray, before sinking back under. Out at sea, Finizen porpoise by now and then (once in a while a whole pod comes up to play). Diving, fish swim by under the sea as dark shadows trailing bubbles. Never battled."] =
    "みずの なかの いきもの(けしき だけ)： その ばしょの ちいさな さかなポケモンが みずから はねて ホエルコや ホエルオーが しおを ふきながら うかびあがります。 うみでは ナミイルカが ときどき とびはね たまに むれで あそびに きます。 ダイビング ちゅうは さかなの かげが あわを ひいて およぎます。 たたかう ことは ありません。",
  ["Little moments in a few special places: ghosts drift through Lavender Town, bug Pokemon dangle from the trees of Petalburg Woods where Slakoth naps and Vigoroth dances on the treetops, and a great Tropius rises out of Fortree's trees. Just for the scenery."] =
    "とくべつな ばしょの ちいさな ひとこま： シオンタウンには ゆうれいが ただよい トウカのもりでは むしポケモンが き から ぶらさがり ナマケロが ひるねを して ヤルキモノが こずえで おどります。 ヒワマキシティでは おおきな トロピウスが き の うえに あらわれます。 けしき だけです。",
  ["Run or bike close to wild Pokemon and they react: weaker ones than your lead Pokemon are startled and run off (small birds fly away), stronger ones get angry and chase you (catching you starts the battle). Walking past disturbs only the skittish (they run) and the territorial (they charge). They also live like their kind: packs and schools keep together, fish leap out of the water, whales blow spouts, sea birds dive for fish, some sleep by night (or by day) and diggers burrow. Off: they just wander on their own."] =
    "はしったり じてんしゃで ちかづくと やせいの ポケモンが はんのう します： せんとうの ポケモンより よわい ものは おどろいて にげ(ちいさな とりは とびさり) つよい ものは おこって おいかけて きます(つかまると せんとうに なります)。 あるいて とおっても おくびょうな ものは にげ なわばりを まもる ものは おそって きます。 また なかまと むれで うごき さかなは みずから とびはね クジラは しおを ふき うみどりは さかなを とりに もぐり よるや ひるに ねむる ものや あなを ほる ものも います。 オフ： ただ ひとりで うろうろ します。",
  ["In towns and cities nothing comes at you: a bird perched in town never swoops down at you, and wild Pokemon there never charge (skittish ones still run off). Walking into one yourself still starts a battle. Off: a town's aggressive birds may swoop at you and territorial Pokemon may charge, as on routes."] =
    "まちの なかでは なにも おそって こない： やねに とまった とりは とびかかって こないし やせいの ポケモンも おいかけて こない (こわがりな ものは いつもどおり にげる)。 じぶんから ぶつかれば いつもどおり せんとうに なる。 オフ： ルートと おなじく まちの あらい とりが とびかかり なわばりを まもる ポケモンが おいかけて くる。",
  ["Overworld sprite style for wild Pokemon and your follower. HGSS / PokeMMO draws each species at its own native size (\"True Size\"), anchored at its feet -- a Snorlax is drawn much bigger than a Rattata."] =
    "やせいの ポケモンと パートナーの スプライト。 HGSS / PokeMMO は それぞれの ポケモンを ほんらいの おおきさで あしもとから えがきます： カビゴンは コラッタより ずっと おおきく えがかれます。",
  ["PMDCollab uses the PMD Explorers-style sprites with fully animated walking and idle loops (species without PMD art fall back to HGSS / PokeMMO)."] =
    "PMDCollab は ふしぎのダンジョンふうの スプライトで あるきも たちすがたも すべて うごきます(PMD の え が ない ポケモンは HGSS / PokeMMO に なります)。",
  ["Builds the Mystery Dungeon sprites and portraits from your imported Explorers of Sky ROM again, from scratch, with the progress bar in the top right corner. Only needed if some of them look wrong or are missing. It turns itself back OFF when it is done."] =
    "インポートした Explorers of Skyの ROMから ふしぎのダンジョンの スプライトと ポートレートを はじめから つくりなおします。みぎうえに しんちょくの バーが でます。おかしく みえたり たりなかったり するときだけ ひつようです。おわると じぶんで オフに もどります。",
  ["Your partner Pokemon walks behind you. Off: it stays in its Poke Ball (its Battle and Forage jobs and Pet / Play / Talk wait until it is out again)."] =
    "パートナーの ポケモンが うしろを ついて あるきます。 オフ： モンスターボールの なかに います(たたかう さがす の やくわりと なでる あそぶ はなす は でてくるまで まちます)。",
  ["Moving a Pokemon to the front of your party makes it your partner. Off: your partner stays until you pick another one in the party menu."] =
    "てもちの せんとうに した ポケモンが パートナーに なります。 オフ： てもちの メニューで えらぶまで パートナーは かわりません。",
  ["A controller shoulder button that switches your partner between Battle and Follow while you walk around -- you call it out like a trainer in battle ('Go! Mudkip!', 'Come back, Mudkip!'). In FireRed / LeafGreen that button then no longer opens Help in the overworld; the other shoulder still does."] =
    "コントローラーの L か R ボタンで あるきながら パートナーを たたかう と ついてくる に きりかえます。 バトルの トレーナーの ように よびかけます(「いけっ！ ミズゴロウ！」「もどれ ミズゴロウ！」)。 ファイアレッド / リーフグリーンでは その ボタンで フィールドの ヘルプは ひらかなく なります。 もう かたほうの ボタンは そのままです。",
  ["The keyboard key that switches your partner between Battle and Follow while you walk around. E and Q are the game's R and L buttons (in FireRed / LeafGreen that one then no longer opens Help in the overworld); R is a free key."] =
    "あるきながら パートナーを たたかう と ついてくる に きりかえる キーボードの キー。 E と Q は ゲームの R と L ボタンです(ファイアレッド / リーフグリーンでは その ボタンで フィールドの ヘルプは ひらかなく なります)。 R は あいている キーです。",
  ["Your partner is always spaced out behind you by its size. On: it glides round when you turn. Off: it snaps straight to its place behind you, step for step like the original games."] =
    "パートナーは いつも おおきさに あわせて うしろに ならびます。 オン： まがる ときに なめらかに まわりこみます。 オフ： むかしの ゲームの ように ひとマスずつ すぐ うしろに つきます。",
  ["Now and then your partner gives off a little puff of its type: embers from a Fire type, droplets from a Water type, leaves, sparks, snow, wisps ... Off: only while you Pet, Play or Talk with it."] =
    "ときどき パートナーから タイプの けむりが ふわっと でます： ほのおタイプは ひのこ みずタイプは しずく ほかにも はっぱ ひばな ゆき おにび‥ オフ： なでる あそぶ はなす の ときだけ。",
  ["When you Fly, the Pokemon that knows Fly carries you instead of the plain bird. Off: the original bird."] =
    "そらを とぶを つかうと ふつうの とりの かわりに そらを とぶを おぼえた ポケモンが はこんで くれる。 オフ: もとの とり。",
  ["Classic Encounters: the original step-based random encounters in grass and water (Surf). Visible wild Pokemon stay active either way. Fishing and Rock Smash are unaffected."] =
    "もとの ゲームの くさむらや なみのりの ランダム エンカウント。 みえる やせいの ポケモンは どちらでも でます。 つりや いわくだきは かわりません。",
  ["Off keeps normal colours. Undiscovered silhouettes species not yet caught in your Pokedex. All silhouettes every visible wild Pokemon."] =
    "オフ： ふつうの いろ。 みはっけん： ずかんで まだ つかまえて いない ポケモンを シルエットに します。 すべて： みえる やせいの ポケモンを ぜんぶ シルエットに します。",
  ["Draw each species at its own size next to you, in either sprite style: small ones knee-high, giants towering over you. Needs the WoobleView mod (with its Field HD option on), or High Res Models in HeartGold and SoulSilver; without it every species is drawn at its sheet's size."] =
    "どちらの スプライトでも ポケモンを ほんらいの おおきさで えがきます： ちいさな ものは ひざの たかさ おおきな ものは みあげる ほど。 WoobleView MOD(Field HD オン)が ひつようです。 ハートゴールド と ソウルシルバー では High Res Models。 ない ときは がぞうの ままの おおきさです。",
  ["Your partner's PMDCollab portrait above its messages when you Pet, Play or Talk with it. Off: the messages show without it."] =
    "なでる あそぶ はなす の とき パートナーの PMDCollab ポートレートを メッセージの うえに だします。 オフ： メッセージだけ。",

  -- the partner's menu
  ["menu|Interact"] = "ふれあう",
  ["menu|Role"] = "やくめ",
  ["menu|Recall"] = "もどす",
  ["menu|Cancel"] = "やめる",
  ["menu|Pet"] = "なでる",
  ["menu|Play"] = "あそぶ",
  ["menu|Talk"] = "はなす",
  ["menu|Back"] = "もどる",
  ["menu|Follow"] = "ついてくる",
  ["menu|Forage"] = "さがす",
  ["menu|Fight"] = "たたかう",
  ["menu|Evolve"] = "しんか",
  ["menu|Learn Move"] = "わざを おぼえる",

  -- the party menu (80 px box; ROLE leaves room for its arrow)
  ["party|ROLE"] = "やくめ",
  ["party|BACK"] = "もどる",
  ["party|FOLLOW"] = "ついてくる",
  ["party|FORAGE"] = "さがす",
  ["party|FIGHT"] = "たたかう",

  -- messages and labels
  ["%s returned to you."] = "%sは もどってきた！",
  ["%s will follow you."] = "%sは ついてくる！",
  ["%s will battle wild Pokemon for you."] = "%sは やせいの ポケモンと たたかう！",
  ["%s will forage for items."] = "%sは どうぐを さがす！",
  ["%s can't do that right now."] = "%sは いまは それが できない。",
  ["%s has nothing to do right now."] = "%sは いま することが ない。",
  ["%s is already doing that."] = "%sは もう そうしている。",
  ["Nothing happened."] = "なにも おきなかった。",
  ["Found %s!"] = "%sを みつけた！",
  ["Feels better!"] = "げんきに なった！",
  ["Two POKéMON are out! There's no clear shot!"] = "ポケモンが ２ひき いる！ ねらいが さだまらない！",
  ["A wild %s group appeared!"] = "やせいの %sの むれが あらわれた！",
  ["%s's group cheers it on!"] = "%sの むれが はげましている！",
  ["%s's power rose!"] = "%sの ちからが あがった！",
  ["an item"] = "どうぐ",
  ["+%d EXP"] = "+%d けいけんち",
  ["Lv.%d!"] = "Lv.%d！",
  ["%s Lv.%d!"] = "%s Lv.%d！",
  ["New move ready!"] = "わざを おぼえられる！",
  ["Ready to evolve!"] = "しんか できる！",
  ["POKeMON"] = "ポケモン",

  -- the partner's words (two lines at most; {name} is its name)
  ["{name} can barely keep\nits eyes open..."] = "{name}は いまにも\nめを とじそうだ‥",
  ["{name} is in a bad way\nand looks close to tears."] = "{name}は ぐあいが わるく\nいまにも なきそうだ",
  ["{name} is hurting badly.\nIt needs help soon!"] = "{name}は ひどく いたそうだ\nはやく てあてが ひつようだ！",
  ["{name} is poisoned and\nlooks miserable."] = "{name}は どくを うけて\nつらそうだ",
  ["{name} winces. The poison\nis really bothering it."] = "{name}は かおを しかめた\nどくが とても つらいようだ",
  ["{name} is burned and\nyelping in pain!"] = "{name}は やけどを して\nいたがっている！",
  ["{name} is scorched and\ncan't settle down."] = "{name}は やけどで\nおちつかない ようすだ",
  ["{name} is paralyzed and\ncan hardly move."] = "{name}は まひして\nほとんど うごけない",
  ["{name} twitches. Its body\nwon't listen to it."] = "{name}は ぴくぴく している\nからだが いうことを きかない",
  ["{name} is frozen stiff\nand shivering."] = "{name}は こおりついて\nふるえている",
  ["{name} is encased in ice\nand looks stunned."] = "{name}は こおりづけで\nぼうぜんと している",
  ["{name} is half asleep\nand swaying a little."] = "{name}は ねむそうに\nゆらゆら している",
  ["{name} can barely stay\nawake right now."] = "{name}は いまにも\nねむって しまいそうだ",
  ["{name} is hurt and\nlooks uneasy."] = "{name}は けがを して\nふあんそうだ",
  ["{name} is limping and\nwinces when it moves."] = "{name}は あしを ひきずり\nうごくたびに いたそうだ",
  ["{name} looks a bit\nworried about its wounds."] = "{name}は きずを\nすこし きにしている",
  ["{name} is a little banged\nup and keeping close."] = "{name}は すこし きずついて\nそばを はなれない",
  ["{name} glares at you.\nIt doesn't trust you yet."] = "{name}は にらんでいる\nまだ しんようして いないようだ",
  ["{name} snorts and looks\nreally annoyed."] = "{name}は はなを ならした\nとても いらいら している",
  ["{name} looks down and\nkeeps its distance."] = "{name}は うつむいて\nはなれた ところに いる",
  ["{name} sighs. It seems\na little lonely."] = "{name}は ためいきを ついた\nすこし さびしそうだ",
  ["{name} looks up at you\ncalmly."] = "{name}は おだやかに\nこちらを みあげている",
  ["{name} is watching you,\nwaiting to see what's next."] = "{name}は こちらを みて\nつぎを まっている",
  ["{name} seems to be in\ngood spirits!"] = "{name}は\nごきげんな ようすだ！",
  ["{name} wags along happily,\nglad you're here."] = "{name}は うれしそうだ\nいっしょで たのしいらしい",
  ["{name} is happy, though\na little sore."] = "{name}は たのしそうだが\nすこし いたむようだ",
  ["{name} smiles, but it's\nfavouring a sore spot."] = "{name}は わらっているが\nいたい ところを かばっている",
  ["{name} is overjoyed to\nsee you!"] = "{name}は あえて\nとても うれしそうだ！",
  ["{name} is beaming with\njoy!"] = "{name}は よろこびで\nかがやいている！",
  ["{name} is brimming with\nenergy and bonds!"] = "{name}は げんきと きずなに\nみちあふれている！",
  ["{name} is full of life.\nIt loves you dearly!"] = "{name}は げんき いっぱいだ\nきみが だいすきなようだ！",
  ["{name} is hunched over.\nIt's a bit cramped here."] = "{name}は せなかを まるめた\nここは すこし きゅうくつだ",
  ["{name} shuffles about.\nThis spot is too tight!"] = "{name}は もぞもぞ している\nここは せますぎる！",
  ["{name} eyes the roof.\nIt wants more room."] = "{name}は やねを みあげた\nもっと ひろい ところが いいようだ",
  ["{name} nudges you.\nIt'd like to move on."] = "{name}が きみを つついた\nさきへ すすみたいようだ",
  ["You pet {name}.\nIt leans into your hand!"] = "{name}を なでた！\nてに すりよってきた！",
  ["You stroke {name}.\nIt closes its eyes happily."] = "{name}を なでた\nうれしそうに めを とじた",
  ["You played with {name}!\nIt's having a blast!"] = "{name}と あそんだ！\nとても たのしそうだ！",
  ["You and {name} romp\naround together!"] = "{name}と いっしょに\nはしりまわった！",
  ["You talked with {name}.\nIt listens closely."] = "{name}に はなしかけた\nじっと きいている",
  ["You chat with {name}.\nIt seems to understand."] = "{name}と おしゃべりした\nわかっている みたいだ",
  ["You gently pet {name}.\nIt takes comfort in it."] = "{name}を やさしく なでた\nすこし おちついたようだ",
  ["{name} tries to play,\nbut it's hurting."] = "{name}は あそぼうと したが\nいたくて できない",
  ["You talk softly to\n{name}. It listens."] = "やさしく はなしかけた\n{name}は きいている",
  ["{name} is hurt and\ncan't play."] = "{name}は けがを して\nあそべない",
  ["{name} is sick and\ncan't play."] = "{name}は ぐあいが わるくて\nあそべない",
  ["{name} is paralyzed and\ncan't play."] = "{name}は まひして\nあそべない",
  ["{name} is too cold and\ncan't play."] = "{name}は こおっていて\nあそべない",
  ["{name} is burning and\ncan't play."] = "{name}は やけどで\nあそべない",
  ["{name} is asleep and\ncan't play."] = "{name}は ねむっていて\nあそべない",
  ["{name} feels better now!"] = "{name}は げんきに なった！",
  ["{name} is wary of\nyou..."] = "{name}は きみを\nけいかい している‥",
  ["{name} is curious\nabout you!"] = "{name}は きみに\nきょうみ しんしんだ！",
  ["{name} is starting\nto like you!"] = "{name}は きみを\nすきに なってきた！",
  ["{name} trusts you!"] = "{name}は きみを しんらい している！",
  ["{name} really likes\nyou!"] = "{name}は きみが\nとても すきだ！",
  ["{name} loves you!"] = "{name}は きみが だいすきだ！",
  ["{name} is already as\nhappy as can be!"] = "{name}は もう\nこのうえなく しあわせだ！",
  ["{name} couldn't possibly\nbe any fonder of you!"] = "{name}は きみのことが\nこれいじょう ないほど すきだ！",
  ["{name} isn't in the\nmood right now."] = "{name}は いまは\nそういう きぶんじゃ ない",
  ["{name} looks away.\nGive it a moment."] = "{name}は そっぽを むいた\nすこし まってあげよう",
  ["{name} has had plenty of\nattention for now."] = "{name}は もう\nじゅうぶん かまってもらった",
  ["{name} seems worn out\nfrom all the fuss."] = "{name}は かまわれすぎて\nつかれた ようすだ",
  ["{name} is fed up!\nIt turns its back on you."] = "{name}は うんざりした！\nせなかを むけてしまった",
  ["{name} wants some space.\nTry again later."] = "{name}は ひとりに なりたいようだ\nまた あとで ためそう",
  ["{name} ignores you.\nIt needs some time alone."] = "{name}は しらんぷりだ\nしばらく ひとりに させよう",

  -- the trainer call-outs (one "|" break each, %s = the partner's name)
  -- the official PMD art (lib/pmd_rip_hud.lua, lib/pmd_notice.lua)
  ["PMD sprites %d%%"] = "PMDスプライト %d%%",
  ["Vivid Worlds: some PMD sprites now\nneed your own Explorers of Sky ROM."] = "PMDスプライトの いちぶに\nExplorers of Skyの ROMが ひつようです。",
  ["Import it in the launcher: select\nVivid Worlds, then Imported files."] = "ランチャーで Vivid Worldsを えらび\nImported filesから インポートしてね。",
  ["Until then, those POKéMON use HGSS\nart. Switch to HGSS sprites only?"] = "それまで その ポケモンは HGSSの えです。\nHGSSスプライトだけに しますか？",
  ["Vivid Worlds: the ROM you imported\nis encrypted and cannot be read."] = "インポートした ROMは あんごうか\nされていて よみこめません。",
  ["PMD sprites need a decrypted .nds:\nreplace it under Imported files."] = "ふくごうした .ndsを Imported files\nで いれなおしてね。",
  ["Vivid Worlds: the file you imported\nis not an Explorers of Sky ROM."] = "インポートした ファイルは\nExplorers of Skyの ROMでは ありません。",
  ["Import a USA or European .nds copy\nunder Imported files (not a .zip)."] = "USAか ヨーロッパの .ndsを Imported\nfilesに いれてね。.zipは だめです。",
  ["Vivid Worlds: building the PMD\nsprites from your ROM stopped."] = "Vivid Worlds: ROMからの PMDスプライト\nづくりが とちゅうで とまりました。",
  ["It carries on where it left off\nthe next time you start the game."] = "つぎに ゲームを はじめると\nとまった ところから つづけます。",
  ["notice|KEEP PMD"] = "PMDの まま",
  ["notice|HGSS ONLY"] = "HGSSだけ",
  ["list:send"] = {
    "いけっ！|%s！", "たのんだぞ|%s！", "ちからを|みせてやれ！", "いってこい|%s！",
    "ゆけっ！|%s！", "でばんだ|%s！", "がんばれ|%s！", "まかせたぞ|%s！",
    "やっつけろ|%s！", "ぜんりょくだ|%s！",
  },
  ["list:recall"] = {
    "もういいぞ|%s！", "もどれ|%s！", "%s よくやった！|もどれ！", "ナイスだ|%s！",
    "ひとやすみだ|%s！", "%s オーケー！|もどれ！", "こっちへ|%s！", "おつかれ|%s！",
    "じゅうぶんだ|%s！", "いいぞ！|もどれ %s！",
  },

  -- Phenomena (lib/phenomena.lua)
  ["option|Phenomena"] = "げんしょう",
  ["Now and then as you walk, grass shakes, a dust cloud rises in a cave, water ripples or a flying Pokemon's shadow passes over. Step on it for a rare Pokemon from any generation, or an item: Gems and evolution stones in dust clouds, Feathers in shadows, sea treasures in rippling water. Appears after your first Badge; Repel does not stop it."] =
    "あるいていると ときどき くさむらが ゆれたり どうくつで すなけむりが あがったり みずが ゆれたり そらを とぶ ポケモンの かげが よぎる。 そこへ ふみこむと どの せだいかの めずらしい ポケモンか どうぐが みつかる。 すなけむりには ジュエルや しんかのいし かげには はね みずには うみの たからもの。 さいしょの バッジを もらってから でる。 むしよけスプレーでは ふせげない。",
  ["You found one %s!"] = "%sを ひとつ みつけた！",
  ["There was one %s, but your BAG is full."] = "%sが あった！ でも バッグが いっぱいだ。",
}
