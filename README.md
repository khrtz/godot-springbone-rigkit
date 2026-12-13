# godot-springbone-rigkit

Godot 4.7 の `SpringBoneSimulator3D` を、JSON の設定からスカートや髪の鎖と当たり判定まで組み立て、慣性・リセット・計測を足すアドオン。

日本語 ・ [English](README.en.md)

![license MIT](https://img.shields.io/badge/license-MIT-1f5fd6?style=flat-square)
![Godot 4.7](https://img.shields.io/badge/Godot-4.7-478cbf?style=flat-square)
![GDScript](https://img.shields.io/badge/GDScript-addon-8a8f98?style=flat-square)

![走っている見本の人型。左は脚の当たり判定なしで、スカートの節が脚に入り込み、入った節が赤い。右はありで、節が脚の外へ押し出されている](docs/images/hero_3d.png)

![歩きから走りまでの 2.5 秒。左は当たり判定なし、右はあり](docs/images/hero_3d.gif)

<sub>見本の人型（円柱の脚、スカート 12 本 × 5 節）を Godot 4.7 の headless・30 fps 固定で動かし、毎コマの節と脚の位置を書き出して Blender（`-b`、EEVEE）で描いたもの。赤い球が脚の中に入った節。人型は体の座標で描いている（進む動きは取り除いてある）。胴は目印だけで、短く描いている。作り直しは `python scripts/make_render.py`。</sub>

![グラフは見本のコースでの、脚に入った節の最大の深さ。当たり判定なしは歩きで 5.4 cm、走りで 6.4 cm、ありは全区間で 0 cm。左の 2 枚は上から見た 4 段目の節の輪と脚の断面](docs/images/hero_penetration.png)

<sub>同じ実行の数値。左の 2 枚は t = 3.02 秒の 4 段目の節を上から見た図で、白抜きの点が脚の中に入った節。作り直しは `python scripts/make_figures.py`。</sub>

---

## 何が解けるのか

`SpringBoneSimulator3D` は揺れの計算をしてくれますが、キャラクターに載せるまでに次のことを自分で書く必要があります。このアドオンはそれをまとめたものです。

| 自分で書くこと | 標準のまま | このアドオン |
| --- | --- | --- |
| 鎖の登録 | 鎖ごとに根元と先端の骨を指定する | 骨の名前の正規表現で、鎖をまとめて見つける（`SpringRig`） |
| 当たり判定 | カプセル・球・平面の節を手で置く | JSON の `colliders` から骨に付けて作る |
| 節ごとの値（硬さ・抵抗・重力・半径） | 節の一覧は最初の更新で作られるので、読み込み時に入れると消える | `rows` を最初の更新のあとに入れ直し、リセットする |
| 体と一緒に動く中心 | 中心の節を自分で用意する | 体と一緒に動いて回る `SpringCenter` を作る |
| 走り出し・止まり・振り向きの揺れ | 体と一緒に動く中心にすると、体の動きを感じなくなる | 根元の加速度をならして `external_force` に入れる（`InertiaFeeder`） |
| 瞬間移動 | `reset()` は 1 コマ遅れて効く（4.7） | 移動を見つけて、そのコマからリセットする |
| 拡大した骨格 | 公式の文書に「拡大した骨格では期待どおり動かない」とある | 大きさをメッシュと骨へ焼き込む（`ScaleBaker`） |
| 確かめ方 | 目で見る | 脚への刺さり、先端の速さ、裾の広がりを headless で数える（`ClothProbe`） |

鎖どうしの拘束（隣の鎖との距離を保つ）は、このアドオンにも標準にもありません。必要なら、KawaiiPhysics の解き方を移植した [godot-bone-cloth](https://github.com/pulppixel/godot-bone-cloth)（MIT、C++ の GDExtension）が候補です（下の「制限と既知の課題」）。

## インストール

Godot 4.7 以上。`addons/springbone_rigkit/` を自分のプロジェクトの `addons/` に写します。

```bash
git clone https://github.com/khrtz/godot-springbone-rigkit
cp -r godot-springbone-rigkit/addons/springbone_rigkit <your-project>/addons/
```

プラグインの有効化は要りません。どれも `class_name` 付きのスクリプトなので、エディターで一度開くか `godot --headless --path <your-project> --import` を実行すると、`SpringRig` などの名前で使えます。

## 最小の使用例

glb の人型にスカートの揺れを付ける例です。見本の [demo/demo_main.gd](demo/demo_main.gd) が同じことを手続きの人型で行っています（同じ形のコードは、見本の人型を 1.6 倍にして headless で動くことを確かめました）。

```gdscript
extends Node3D

@onready var figure: Node3D = $Figure   # glb を置いた節。1.6 倍に拡大してある

func _ready() -> void:
	# 骨格に拡大を残さない。焼き込んだ倍率を設定の長さに掛ける
	var s := ScaleBaker.bake_node_scale(figure)
	var rig := SpringRig.new()
	rig.name = "SpringRig"
	rig.skeleton = figure.find_child("Skeleton3D", true, false) as Skeleton3D
	rig.config_file = "res://skirt_rig.json"
	rig.length_scale = s
	rig.inertia_target = figure      # この節の動きで慣性を入れる
	rig.use_physics_step = true      # 揺れを物理のコマで回す（30 / 60 fps で同じ揺れになる）
	figure.add_child(rig)            # _ready で組み立てる

func on_teleport() -> void:
	$Figure/SpringRig.reset()          # 場面の切り替えなど。2 m を超える跳びは自動で見つける
```

`skirt_rig.json` の形（長さはモデルの単位、当たり判定は骨の座標で +Y が骨の向き）:

```json
{
  "chains": [{
    "name": "skirt",
    "root": "^skirt_c\\d+_1$", "member": "^skirt_c\\d+_\\d+$",
    "stiffness": [2.0, 0.9], "drag": 0.6, "gravity": 0.4, "radius": 0.015, "end_length": 0.1,
    "center": "node", "axis": "all", "inertia": 0.05, "inertia_max": 0.6,
    "colliders": ["thigh_l", "thigh_r", "shin_l", "shin_r", "floor"],
    "overrides": { "^skirt_c00_1$": { "stiffness": [2.4, 1.2] } }
  }],
  "colliders": [
    { "name": "thigh_l", "bone": "LeftUpLeg", "shape": "capsule", "radius": 0.06, "height": 0.45, "offset": [0, 0.22, 0] },
    { "name": "knee_l", "bone": "LeftLeg", "shape": "sphere", "radius": 0.065 },
    { "name": "floor", "shape": "plane", "offset": [0, 0.01, 0] }
  ]
}
```

- `root` に合う骨のうち、親が `member` に合わないものが鎖の根元。子をたどって先端まで 1 本の鎖にする。
- `center`: `"node"`（体と一緒に動いて回る節、既定）、`"world"`、骨の名前。
- `colliders` を書かなければ全部、`[]` なら当たり判定なし。
- `rows`: 根元から節ごとの `{stiffness, drag, gravity, radius, axis}`。最後の行は残りの節に繰り返す。
- `overrides`: 根元の骨の名前の正規表現ごとに、鎖単位で値を上書きする（スリットの縁だけ硬くする、など）。

インスペクターで作るなら、`SpringRigConfig`（Resource）に `SpringChainGroup` と `SpringColliderDef` を並べて `SpringRig.config` に入れます。

## API の要点

| クラス | 主なもの |
| --- | --- |
| `SpringRig`（Node） | `skeleton`、`config` / `config_file`、`length_scale`、`center_node`、`inertia_target`、`use_physics_step`、`build()`、`clear()`、`reset()`、`get_simulators()`、`get_simulator(name)`、`has_pending_rows()`、`static find_chains(sk, group)`、`static reset_simulator(sim)`、シグナル `built`・`rows_applied` |
| `SpringRigConfig`（Resource） | `groups`、`colliders`、`static from_json_file / from_json_string / from_dict`、`static apply_dict(group, dict)`、`get_group(name)`、`get_collider(name)` |
| `SpringChainGroup`（Resource） | `root_pattern`、`member_pattern`、`stiffness`（根元, 先端）、`drag`、`gravity`、`radius`、`end_length`、`center`、`rotation_axis`、`inertia_gain`、`inertia_max`、`collider_names`、`overrides`、`rows` |
| `SpringColliderDef`（Resource） | `shape`（CAPSULE / SPHERE / PLANE）、`bone`、`radius`、`height`、`offset`、`rotation_degrees` |
| `InertiaFeeder`（Node） | `target`、`time_constant`（0.08 秒）、`teleport_distance`（2 m）、`reset_on_teleport`、`add_simulator(sim, gain, max)`、`step(pos, dt)`、`reset_state()`、シグナル `teleported` |
| `ScaleBaker`（RefCounted） | `static bake_node_scale(model, anim_player = null) -> float`、`static bake(root, skeleton, s, anim_player = null)`、`static scaled_mesh(mesh, s)` |
| `ClothProbe`（Node） | `simulators`、`reference_volumes`（測る脚の形。`SpringColliderDef`）、`flare_bone`、`phase`、`surface_samples`、`attach()`、`sample()`、`report()`、`get_chain_points()`、`depth_at(p)`、`save_csv(path)` |

## 仕組み

![設定ファイルから SpringRig が作るもの。鎖のグループ、当たり判定、中心の節、節ごとの値、慣性](docs/images/build_pipeline.png)

1 つのグループが 1 つの `SpringBoneSimulator3D` になり、鎖 1 本が設定 1 つになります。当たり判定はシミュレーターの子の `SpringBoneCollisionCapsule3D` / `Sphere3D` / `Plane3D` として作り、グループの `colliders` に名前のあるものだけを付けます。

### 慣性の入れ方

![根元の位置から速度、加速度、ならし（時定数 0.08 秒）、係数を掛けて external_force へ。下は係数 0、0.05、0.2 での裾の広がり](docs/images/inertia_feed.png)

中心を「体と一緒に動いて回る節」にすると、一定の速さで歩いても裾は後ろに流れません。その代わり、走り出しや止まりも感じなくなります。`InertiaFeeder` は毎コマ、根元の水平の速度の差から加速度を出し、指数のならし（時定数 0.08 秒）をかけて、`external_force = -加速度 × 係数`（長さに上限）を入れます。一定の速さでは加速度が 0 なので、歩き続けている間は何もしません。2 m を超える跳びは瞬間移動として扱い、履歴を捨てます。

### 値の表

![スカートの値。硬さ 2.0 から 0.9、抵抗 0.6、重力 0.4、節の半径 0.015 m など](docs/images/tuned_values.png)

値は元のプロジェクト（非公開のゲームの人型キャラクター）で合わせたものです。見本の `demo/skirt_rig.json` も同じ値です。

## 実測の数値

### 見本の人型（このリポジトリで再現できる）

条件: `demo/demo_figure.gd` の手続きの人型（腰の高さ 0.95 m、太もも半径 0.065 m、すね 0.05 m、スカート 12 本 × 5 節・長さ 0.55 m）。`demo/demo_course.gd` のコース（待機 → 1.2 m/秒で歩く → 0.15 秒で 180° 振り向く → 歩く → 3.0 m/秒で走る → 急に止まる → 5 m 瞬間移動）。Godot 4.7-stable（公式）、Windows 11、`--headless --fixed-fps 30`。脚への刺さりは、脚の円柱（当たり判定と同じ太さ）に入った節と先端の深さ。数値は `python scripts/make_figures.py` が出すもの。

| 区間 | 揺れ骨なし（腰に固定） | 揺れ骨、当たり判定なし | 揺れ骨＋当たり判定 |
| --- | --- | --- | --- |
| 歩き：節の最大の深さ／同時に入った節 | 3.9 cm／6 | 5.4 cm／8 | **0 cm／0** |
| 歩き：刺さったコマ | 58 / 90 | 65 / 90 | **0 / 90** |
| 走り：節の最大の深さ／同時に入った節 | 5.9 cm／7 | 6.4 cm／9 | **0 cm／0** |
| 走り：刺さったコマ | 41 / 45 | 44 / 45 | **0 / 45** |
| 鎖と鎖の間（各段 3 点）の最大の深さ：歩き／走り | 4.7／5.2 cm | 4.9／6.1 cm | 3.3／5.2 cm |
| 先端の速さの最大（体の座標で）：歩き／走り | 0.09／0.23 m/秒 | 0.70／0.97 m/秒 | 1.04／2.62 m/秒 |
| 裾の広がりの最大：歩き／走り | 0.23／0.23 m | 0.32／0.35 m | 0.32／0.39 m |

- 立っている間の先端の速さの平均は 0.020 m/秒（揺れ骨による震えはほぼない）。
- 当たり判定は節にしか効きません。鎖と鎖の間（布の面に当たる所）は、当たり判定があっても歩きで 3.3 cm、走りで 5.2 cm 脚に入ります（下の「制限と既知の課題」）。

慣性の係数（止まった直後の 1.5 秒の裾の広がりの最大、振り向きの先端の速さの平均）:

| 係数 | 止まりの広がり | 振り向きの先端の速さ |
| --- | --- | --- |
| 0（入れない） | 0.322 m | 0.39 m/秒 |
| 0.05（スカートの既定） | 0.436 m | 0.95 m/秒 |
| 0.2 | 0.462 m | 1.25 m/秒 |

瞬間移動（5 m）の瞬間の先端の跳び（体の座標で）と、その後 1.5 秒の先端の速さの最大:

| 中心とリセット | 跳び | その後の最大 |
| --- | --- | --- |
| 世界、リセットなし | 0.785 m | 32.4 m/秒 |
| 世界、標準の `reset()` | 1 コマだけ広がり 0.70 m、次のコマで 24.1 m/秒で戻る | — |
| 世界、`SpringRig.reset_simulator()`（そのコマから効く） | 0.028 m | 0.12 m/秒 |
| 体と動く節、リセットなし | 0.000 m | 0.00 m/秒 |
| 体と動く節、リセットあり | 0.028 m | 0.12 m/秒 |

コマの速さ（走りの先端の速さの最大）:

| 揺れ骨を回すコマ | 30 fps | 60 fps |
| --- | --- | --- |
| 描画のコマ（標準） | 2.622 m/秒 | 3.102 m/秒 |
| 物理のコマ（`use_physics_step`、60 Hz） | 3.102 m/秒 | 3.102 m/秒 |

拡大: 1.5 倍の人型で歩きの裾の広がりは、焼き込み 0.468 m（1 倍の 1.47 倍）、節の拡大のまま 0.478 m（1.50 倍）。重力と硬さは長さと一緒に拡大されないので、焼き込むと 2 % ほど揺れ方が変わります。

### 元のプロジェクト（再現できない数値、参考）

条件: 非公開のゲームの人型キャラクター（スカート 12 本 × 5 節、後ろ髪 7 本 × 6 節）、Godot 4.7.2、headless の計測スクリプト（`ClothProbe` の元）。脚への刺さりは、体のメッシュから測った脚の太さに対して数えた。

| 測ったこと | 結果 |
| --- | --- |
| 歩き：刺さった節の数／最大の深さ | 揺れ骨なし 14／10.2 cm → 揺れ骨＋当たり判定 8／2.3 cm（30 fps）、8／1.9 cm（60 fps） |
| 走り：同上 | 15／9.2 cm → 6／3.8 cm（30 fps）、7／7.8 cm（60 fps） |
| 節ごとの値を最初の更新のあとに入れ直さなかった | 裾の先が 9 m/秒、広がり 1.16 m まで暴れた |
| 中心を世界にした | 一定の速さで歩くだけで裾が後ろに流れたまま（広がり 0.66 m） |
| 体と一緒に動くが回らない節を中心にした | 向き 0° のときしか当たり判定が効かず、180° 振り向いたあと脚がスカートを素通りした |
| 30 fps と 60 fps | 後ろ髪の先の速さの山が 0.8 と 2.0 m/秒 |
| 節を一様に拡大した場合と焼き込んだ場合 | 歩きの裾の広がり 0.456 / 0.455 m で差はなかった（4.7.2） |
| 後ろ髪の両端の鎖を柔らかい値にした | 止まって 0.9 秒後に肩から滑り落ちた（先端 2.07 m/秒、60 fps）。端だけ硬くして 0.71 m/秒 |

## 設計の判断

- **揺らす部分は揺れ骨だけで持たせ、脚のウェイトは入れない。めり込みは当たり判定で防ぐ。** 元のプロジェクトのオーナーの方針です。スカートの頂点に太ももの重みが入っていると、脚を出したとき布が脚と一緒に伸びます（元のプロジェクトの自動の重みで、辺の伸びが最大 22 倍）。見本の人型も、スカートの頂点は鎖の骨にだけ重みを持ちます。脚との干渉は、脚のカプセルと膝の球の当たり判定で押し出します。
- **中心は体と一緒に動いて回る節。** 世界を中心にすると歩いている間ずっと裾が流れ、回らない節では振り向いたあと当たり判定が外れました（上の表）。
- **慣性は力で戻す。** 体と動く中心にすると失う「体の動き」を、加速度だけ `external_force` で戻します。位置を 2 回差分した値はコマごとにばらつくので、ならしてから使います。0.08 秒は元のプロジェクトで使った値です。
- **リセットはそのコマから効かせる。** 4.7 の `reset()` は再初期化を次のコマへ遅らせるので、瞬間移動のコマに伸びた鎖が 1 コマ映ります。`SpringRig.reset_simulator()` は `mutable_bone_axes` を同じ値で入れ直して、その場で初期化の印を付けます（4.7 の実装に頼った方法）。
- **大きさは焼き込む。** 公式の文書の警告に合わせて、骨格とその上の節を 1 倍に保ちます。4.7 では節の拡大でも結果はほぼ同じでした（上の表）。

### 試して捨てたもの（元のプロジェクト）

- 抵抗（drag）を上げる: 止まったあと、ゆっくりずれ続けて落ち着きが遅くなった。裾を硬くする方が早く落ち着いた。
- 瞬間移動のときだけしばらく抵抗を上げる（0.5〜1.2 秒）: 戻した時点で揺れ出した。
- リセットのあと骨を手で 60 回進めてなじませる（`MANUAL` の更新）: 収まらず、14 m/秒で跳ねた。
- 回転の軸を 1 本（外へ開く向き）に絞る: 刺さりが増えた（歩きで刺さる布の頂点 463 → 1,471）。
- 慣性の係数を 0.025 に下げて走りの広がりを抑える: ほとんど変わらなかった（0.825 → 0.85〜0.87 m）。広がりは脚の当たり判定に押されて起きていた。
- 当たり判定を測った脚の太さのままにする: 静止の時点で節が脚の中にあり、外へ押し出されて広がった。約 2 cm 細くした。
- 計測で骨格を手で進める（`MANUAL` ＋ `advance()`）: 揺れ骨の結果が出なかった。エンジンのループを回す形にした（このアドオンの計測も同じ）。

## 制限と既知の課題

- **コマの速さで揺れが変わる。** 4.7 の `SpringBoneSimulator3D` は、更新ごとに速度へ `(1 - drag)` を掛け、硬さと重力は `× Δt` の移動として足します（エンジンのソースの `_process_joints`）。更新の回数が変わると揺れ方が変わり、見本では走りの先端の速さが 30 fps で 2.62、60 fps で 3.10 m/秒でした。`use_physics_step` で物理のコマ（既定 60 Hz）に回すと 30 / 60 fps で同じ値になります。ただし物理の刻みの数（`physics_ticks_per_second`）を変えると、やはり揺れ方が変わります。値を刻みに合わせて直す計算は入れていません。
- **鎖どうしの拘束がない。** 隣の鎖との距離を保たないので、脚が鎖の間に入ると布の面は脚に刺さり（見本の走りで 5.2 cm）、走りで裾が角張ることがあります。[godot-bone-cloth](https://github.com/pulppixel/godot-bone-cloth)（MIT、KawaiiPhysics の移植、C++ の GDExtension）は隣の鎖との拘束を持ちます。ただし 2026-11 時点で v0.2.0 は「不安定」と表示されていました。このアドオンとの比べは行っていません。
- **当たり判定は節（点と半径）にしか効かない。** 布の頂点は見ていません。`ClothProbe` の `surface_samples` は鎖の間を直線で近似したもので、スキニングした頂点ではありません。
- **Y 字の鎖は扱えない**（標準の制限）。`find_chains` は分かれ目で最初の子だけをたどります。
- **`reset_simulator()` は 4.7 の実装に頼っています。** 将来の版で `reset()` がその場で効くようになれば不要です。
- `InertiaFeeder` を自動で更新させると、体を動かすスクリプトと揺れ骨との順番によって力が 1 コマ遅れることがあります。順番が大事なら `auto_update = false` にして `step()` を自分で呼んでください（見本のコースはそうしています）。
- 慣性は水平の動きだけです（ジャンプの上下は入れない）。

## テスト

```bash
godot --headless --path . --import
godot --headless --fixed-fps 30 --path . -s tests/run_tests.gd
godot --headless --fixed-fps 60 --path . -s tests/run_tests.gd
```

見本の人型をコースで動かし、次を確かめます（14 件）: JSON の読み込み、組み立て（鎖・上書き・中心の節・当たり判定の数）、節ごとの値が最初の更新のあとに入ること、当たり判定ありで節が脚に入らないこと（0.5 cm 以下）とないときは入ること（3 cm 以上）、先端の速さ（歩きで 2 m/秒以下）、立っている間の静けさ、裾の広がりの上限、瞬間移動のリセット、慣性の係数で止まりの揺れが変わること、`ScaleBaker`、物理のコマで 30 / 60 fps が同じになること（Godot をもう 2 回起動して比べる）。CI は ubuntu で Godot 4.7 を headless で動かします（[.github/workflows/ci.yml](.github/workflows/ci.yml)）。

計測だけなら `godot --headless --fixed-fps 30 --path . -s tools/measure.gd -- [--no-colliders] [--inertia 0.2] [--physics] [--csv out.csv]` が区間ごとの数値を JSON で出します。

## 図の作り直し

```bash
pip install matplotlib numpy
python scripts/make_figures.py --godot <godot の実行ファイル>
```

Godot を headless で動かし（窓を出さない）、`out/figdata/` に CSV を残して `docs/images/` の 4 枚を描きます。

3D の絵（`hero_3d.png`、`hero_3d.gif`）は Blender（5.1 で確かめた）と Pillow で作ります。

```bash
pip install pillow matplotlib
python scripts/make_render.py --godot <godot の実行ファイル> --blender <blender の実行ファイル>
```

Godot の headless で 1.5〜7.5 秒の毎コマを `out/render/*.json` に書き出し（`tools/measure.gd --record`）、Blender をバックグラウンド（`-b`）で動かして EEVEE で描き、文字を足します。

## ライセンス

MIT（[LICENSE](LICENSE)）。モデル・学習済みの重み・外部のデータは使っていません。見本の人型とスカートはスクリプトで作っています。

| 使うもの | 用途 | ライセンス |
| --- | --- | --- |
| Godot Engine 4.7 | 実行・テスト | MIT |
| matplotlib | 図の作成（任意） | matplotlib License（PSF 型） |
| NumPy | 図の作成（任意） | BSD-3-Clause |
| Blender | 3D の絵の作成（任意、ツールとして使うだけ） | GPL-2.0-or-later（描いた絵には及ばない） |
| Pillow | 3D の絵の文字と GIF（任意） | MIT-CMU（HPND） |
