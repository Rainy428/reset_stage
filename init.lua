-- reset_marker/init.lua
local modname = minetest.get_current_modname()
local storage = minetest.get_mod_storage()

-- ===== 設定 =====
local MAX_VOLUME = 200000  -- 範囲がデカすぎる事故防止（必要なら増やしてOK）

-- ===== ユーティリティ =====
local function pos_to_key(pos)
  return ("%d,%d,%d"):format(pos.x, pos.y, pos.z)
end

local function key_to_pos(key)
  local x, y, z = key:match("^(-?%d+),(-?%d+),(-?%d+)$")
  if not x then return nil end
  return { x = tonumber(x), y = tonumber(y), z = tonumber(z) }
end

local function sort_minmax(a, b)
  return {
    x = math.min(a.x, b.x),
    y = math.min(a.y, b.y),
    z = math.min(a.z, b.z),
  }, {
    x = math.max(a.x, b.x),
    y = math.max(a.y, b.y),
    z = math.max(a.z, b.z),
  }
end

local function region_volume(p1, p2)
  local dx = math.abs(p1.x - p2.x) + 1
  local dy = math.abs(p1.y - p2.y) + 1
  local dz = math.abs(p1.z - p2.z) + 1
  return dx * dy * dz
end

local function st_key(group_id, suffix)
  return ("g:%s:%s"):format(group_id, suffix)
end

local function valid_group_id(s)
  if not s or s == "" then return false end
  -- 英数字 + - + _ のみ許可（A-1 みたいなのOK）
  if s:match("^[%w%-%_]+$") then return true end
  return false
end

local function get_group_id_from_meta(pos)
  local meta = minetest.get_meta(pos)
  local gid = meta:get_string("group_id")
  if gid == "" then return nil end
  return gid
end

local function set_group_id_to_meta(pos, gid)
  local meta = minetest.get_meta(pos)
  meta:set_string("group_id", gid)
  meta:set_string("infotext", ("ResetMarker (%s)\nGroup: %s"):format(minetest.get_node(pos).name, gid))
end

local function update_marker_storage(node_name, group_id, pos)
  if node_name == "reset_marker:marker1" then
    storage:set_string(st_key(group_id, "m1"), pos_to_key(pos))
  elseif node_name == "reset_marker:marker2" then
    storage:set_string(st_key(group_id, "m2"), pos_to_key(pos))
  end
end

local function read_marker_positions(group_id)
  local k1 = storage:get_string(st_key(group_id, "m1"))
  local k2 = storage:get_string(st_key(group_id, "m2"))
  local p1 = (k1 ~= "" and key_to_pos(k1)) or nil
  local p2 = (k2 ~= "" and key_to_pos(k2)) or nil
  return p1, p2
end

local function snapshot_exists(group_id)
  local s = storage:get_string(st_key(group_id, "snap"))
  return (s ~= nil and s ~= "")
end

local function clear_all_for_group(group_id)
  storage:set_string(st_key(group_id, "m1"), "")
  storage:set_string(st_key(group_id, "m2"), "")
  storage:set_string(st_key(group_id, "snap"), "")
end
local function sanitize_for_serialize(v)
  local t = type(v)
  if t == "userdata" then
    -- ItemStack っぽいやつは文字列化（安全）
    local ok, s = pcall(function()
      return ItemStack(v):to_string()
    end)
    if ok then return s end
    return nil
  elseif t == "table" then
    local out = {}
    for k, vv in pairs(v) do
      local kk = (type(k) == "userdata") and tostring(k) or k
      out[kk] = sanitize_for_serialize(vv)
    end
    return out
  else
    return v
  end
end

local function sanitize_meta_table(meta_tbl)
  if type(meta_tbl) ~= "table" then return nil end

  -- fields はだいたい安全
  if meta_tbl.fields then
    meta_tbl.fields = sanitize_for_serialize(meta_tbl.fields)
  end

  -- inventory が危険地帯：ItemStack userdata を itemstring にする
  if meta_tbl.inventory and type(meta_tbl.inventory) == "table" then
    for listname, list in pairs(meta_tbl.inventory) do
      if type(list) == "table" then
        for i = 1, #list do
          -- ここで確実に文字列化
          list[i] = ItemStack(list[i]):to_string()
        end
      end
    end
  end

  return meta_tbl
end

-- ===== スナップショット処理 =====
local function take_snapshot(group_id, p1, p2)
  local mn, mx = sort_minmax(p1, p2)
  local vol = region_volume(mn, mx)
  if vol > MAX_VOLUME then
    return nil, ("範囲が大きすぎる (%d blocks). 上限=%d"):format(vol, MAX_VOLUME)
  end

  local data = {
    version = 1,
    min = mn,
    max = mx,
    nodes = {}, -- [pos_key] = {name=..., param1=..., param2=..., meta=...}
  }

  for z = mn.z, mx.z do
    for y = mn.y, mx.y do
      for x = mn.x, mx.x do
        local pos = {x=x, y=y, z=z}
        local node = minetest.get_node(pos)

        -- ノードメタも含める（必要ないならここ削って軽量化可）
        local meta = minetest.get_meta(pos)
        local meta_tbl = sanitize_meta_table(meta:to_table())

        data.nodes[pos_to_key(pos)] = {
          name = node.name,
          param1 = node.param1,
          param2 = node.param2,
          meta = meta_tbl,
        }
      end
    end
  end

  storage:set_string(st_key(group_id, "snap"), minetest.serialize(data))
  return true
end

local function restore_snapshot(group_id)
  local raw = storage:get_string(st_key(group_id, "snap"))
  if raw == "" then
    return nil, "スナップショットがありません"
  end

  local data = minetest.deserialize(raw)
  if type(data) ~= "table" or type(data.nodes) ~= "table" then
    return nil, "スナップショットが壊れています"
  end

  local mn = data.min
  local mx = data.max
  if not mn or not mx then
    return nil, "スナップショット範囲が不正です"
  end

  local vol = region_volume(mn, mx)
  if vol > MAX_VOLUME then
    return nil, ("スナップショット範囲が大きすぎる (%d blocks). 上限=%d"):format(vol, MAX_VOLUME)
  end

  -- 置換（単純に全部 set_node する）
  -- ※高速化したいなら VoxelManip 版にする
  for z = mn.z, mx.z do
    for y = mn.y, mx.y do
      for x = mn.x, mx.x do
        local pos = {x=x, y=y, z=z}
        local key = pos_to_key(pos)
        local nd = data.nodes[key]
        if nd then
          minetest.set_node(pos, {name = nd.name, param1 = nd.param1 or 0, param2 = nd.param2 or 0})
          if nd.meta then
            local meta = minetest.get_meta(pos)
            meta:from_table(nd.meta)
          end
        end
      end
    end
  end

  return true
end

-- ===== フォーム（設定） =====
local player_ctx = {}  -- [playername] = {pos=..., mode="group"|"reset"}
local pickup_cooldown = {} -- [playername] = us_time

local PICKUP_BUFFER_NODE = "reset_marker:pickup_buffer"

local function same_pos(a, b)
  if not a or not b then return false end
  return a.x == b.x and a.y == b.y and a.z == b.z
end

local function same_pointed_node(pos, pointed_thing)
  return pointed_thing
    and pointed_thing.type == "node"
    and pointed_thing.under
    and same_pos(pointed_thing.under, pos)
end

local function cooldown_ok(playername, key, us)
  if not playername or playername == "" then return false end

  key = tostring(key or "pickup")
  us = tonumber(us) or 300000

  pickup_cooldown[key] = pickup_cooldown[key] or {}

  local now = minetest.get_us_time()
  local last = pickup_cooldown[key][playername] or 0
  if now - last < us then
    return false
  end

  pickup_cooldown[key][playername] = now
  return true
end

local function add_item_to_player(player, pos, itemname)
  if not player or not player:is_player() then return false end

  local stack = ItemStack(itemname)
  local inv = player:get_inventory()

  if inv and inv:room_for_item("main", stack) then
    inv:add_item("main", stack)
  else
    minetest.add_item(pos, stack)
  end

  return true
end

local function formspec_group(nodepos, group_id, extra_lines)
  group_id = group_id or ""
  extra_lines = extra_lines or ""

  return table.concat({
    "formspec_version[4]",
    "size[9,5.4]",
    "label[0.4,0.4;Group ID を設定（英数字・-・_）]",
    ("field[0.4,1.2;8.2,0.8;gid;Group ID;%s]"):format(minetest.formspec_escape(group_id)),
    "button[0.4,2.2;4.0,0.9;save_gid;保存]",
    "button_exit[4.6,2.2;4.0,0.9;cancel;閉じる]",
    ("textarea[0.4,3.3;8.2,1.8;info;;%s]"):format(minetest.formspec_escape(extra_lines)),
  })
end

local function formspec_reset(nodepos, group_id)
  local p1, p2 = nil, nil
  local have_gid = (group_id and group_id ~= "")
  local lines = {}

  if not have_gid then
    table.insert(lines, "Group ID が未設定。まず Shift+左クリック で設定してね。")
  else
    p1, p2 = read_marker_positions(group_id)
    table.insert(lines, ("Group: %s"):format(group_id))
    table.insert(lines, ("Marker1: %s"):format(p1 and pos_to_key(p1) or "(未設定)"))
    table.insert(lines, ("Marker2: %s"):format(p2 and pos_to_key(p2) or "(未設定)"))
    table.insert(lines, ("Snapshot: %s"):format(snapshot_exists(group_id) and "あり" or "なし"))

    if p1 and p2 then
      local mn, mx = sort_minmax(p1, p2)
      local vol = region_volume(mn, mx)
      table.insert(lines, ("Range volume: %d blocks (上限 %d)"):format(vol, MAX_VOLUME))
    end
  end

  local can_save = (have_gid and p1 and p2) and "true" or "false"
  local can_clear = (have_gid and snapshot_exists(group_id)) and "true" or "false"

  return table.concat({
    "formspec_version[4]",
    "size[10,6.2]",
    "label[0.4,0.4;Reset ノード設定]",
    ("button[0.4,1.1;4.6,0.9;open_gid;Group ID 設定]"),
    ("button[5.0,1.1;4.6,0.9;save_snapshot;保存（スナップショット）]"),
    ("button[5.0,2.2;4.6,0.9;clear_snapshot;スナップショット削除]"),
    ("textarea[0.4,2.2;4.6,3.8;hint;;左クリックで復元（リセット）\nShift+AUX1+左パンチで回収\n\nマーカー2つ置いてから保存すると動く]"),
    ("textarea[0.4,4.2;9.2,1.8;status;;%s]"):format(minetest.formspec_escape(table.concat(lines, "\n"))),

    -- ボタン無効化（formspec v4）
    ("set_focus[gid;true]"),
    ("style[save_snapshot;opacity=%s]"):format((have_gid and p1 and p2) and "1.0" or "0.35"),
    ("style[clear_snapshot;opacity=%s]"):format((have_gid and snapshot_exists(group_id)) and "1.0" or "0.35"),
  })
end

local function show_group_form(player, pos)
  local name = player:get_player_name()
  local gid = get_group_id_from_meta(pos) or ""
  player_ctx[name] = {pos = vector.new(pos), mode = "group"}
  minetest.show_formspec(name, "reset_marker:cfg", formspec_group(pos, gid, "Shift+左クリック でこの画面を開きます"))
end

local function show_reset_form(player, pos)
  local name = player:get_player_name()
  local gid = get_group_id_from_meta(pos) or ""
  player_ctx[name] = {pos = vector.new(pos), mode = "reset"}
  minetest.show_formspec(name, "reset_marker:cfg", formspec_reset(pos, gid))
end

minetest.register_on_player_receive_fields(function(player, formname, fields)
  if formname ~= "reset_marker:cfg" then return false end
  local pname = player:get_player_name()
  local ctx = player_ctx[pname]
  if not ctx or not ctx.pos then return false end
  local pos = ctx.pos

  if fields.quit or fields.cancel then
    player_ctx[pname] = nil
    return true
  end

  local node = minetest.get_node(pos)
  if not node or node.name == "air" then
    minetest.chat_send_player(pname, "対象ノードが存在しません")
    player_ctx[pname] = nil
    return true
  end

  -- ResetフォームからGroupフォームへ
  if fields.open_gid then
    show_group_form(player, pos)
    return true
  end

  if fields.save_gid then
    local gid = (fields.gid or ""):gsub("%s+", "")
    if not valid_group_id(gid) then
      minetest.chat_send_player(pname, "Group ID が不正です（英数字・-・_のみ）")
      return true
    end

    set_group_id_to_meta(pos, gid)
    update_marker_storage(node.name, gid, pos)
    minetest.chat_send_player(pname, ("Group ID を保存: %s"):format(gid))

    -- resetノードならリセット用フォーム再表示
    if node.name == "reset_marker:reset" then
      show_reset_form(player, pos)
    else
      show_group_form(player, pos)
    end
    return true
  end

  if fields.save_snapshot then
    local gid = get_group_id_from_meta(pos)
    if not gid then
      minetest.chat_send_player(pname, "Group ID を先に設定してね")
      return true
    end

    local p1, p2 = read_marker_positions(gid)
    if not (p1 and p2) then
      minetest.chat_send_player(pname, "Marker1 と Marker2 が揃っていません")
      return true
    end

    local ok, err = take_snapshot(gid, p1, p2)
    if not ok then
      minetest.chat_send_player(pname, "保存失敗: " .. (err or "unknown"))
      return true
    end
    minetest.chat_send_player(pname, "スナップショットを保存しました")
    show_reset_form(player, pos)
    return true
  end

  if fields.clear_snapshot then
    local gid = get_group_id_from_meta(pos)
    if not gid then
      minetest.chat_send_player(pname, "Group ID が未設定です")
      return true
    end
    storage:set_string(st_key(gid, "snap"), "")
    minetest.chat_send_player(pname, "スナップショットを削除しました")
    show_reset_form(player, pos)
    return true
  end

  return false
end)

local function pickup_buffered(pos, node, player, cd_key, cd_us, delay)
  if not player or not player:is_player() then return false end

  local pname = player:get_player_name()
  if not cooldown_ok(pname, cd_key or "pickup", cd_us or 300000) then
    return true
  end

  delay = delay or 0.15

  -- 先に必要情報を読む
  local gid = get_group_id_from_meta(pos)
  local itemname = node.name

  -- いったんバッファノードへ差し替え
  minetest.swap_node(pos, {name = PICKUP_BUFFER_NODE})

  minetest.after(delay, function()
    local node_now = minetest.get_node_or_nil(pos)
    if node_now and node_now.name == PICKUP_BUFFER_NODE then
      minetest.remove_node(pos)
    end

    add_item_to_player(player, pos, itemname)

    -- ストレージ掃除
    if gid then
      if itemname == "reset_marker:marker1" then
        storage:set_string(st_key(gid, "m1"), "")
      elseif itemname == "reset_marker:marker2" then
        storage:set_string(st_key(gid, "m2"), "")
      elseif itemname == "reset_marker:reset" then
        clear_all_for_group(gid)
      end
    end

    if player and player:is_player() then
      minetest.chat_send_player(player:get_player_name(), "回収しました")
    end
  end)

  return true
end

local function on_punch_common(pos, node, puncher, pointed_thing)
  if not puncher or not puncher:is_player() then return end
  local pname = puncher:get_player_name()
  local ctrl = puncher:get_player_control()

  -- ノード以外は無視
  if not pointed_thing or pointed_thing.type ~= "node" then
    return
  end

  -- 回収優先（Shift + AUX1 + 左パンチ）
  if ctrl and ctrl.sneak and ctrl.aux1 then
    -- 狙ったノード以外は拾わない
    if not same_pointed_node(pos, pointed_thing) then
      return
    end

    pickup_buffered(
      pos,
      node,
      puncher,
      "reset_marker_pickup",
      350000,
      0.10
    )
    return
  end

  -- 設定フォーム（Shift + 左クリック）
  if ctrl and ctrl.sneak then
    if node.name == "reset_marker:reset" then
      show_reset_form(puncher, pos)
    else
      show_group_form(puncher, pos)
    end
    return
  end

  -- reset ノードだけ：通常左クリックで復元
  if node.name == "reset_marker:reset" then
    local gid = get_group_id_from_meta(pos)
    if not gid then
      minetest.chat_send_player(pname, "Group ID が未設定です（Shift+左クリックで設定）")
      return
    end

    local ok, err = restore_snapshot(gid)
    if not ok then
      minetest.chat_send_player(pname, "復元失敗: " .. (err or "unknown"))
      return
    end

    minetest.chat_send_player(pname, "復元しました")
  end
end

local function on_construct_common(pos)
  local meta = minetest.get_meta(pos)
  local gid = meta:get_string("group_id")
  if gid ~= "" then
    meta:set_string("infotext", ("ResetMarker (%s)\nGroup: %s"):format(minetest.get_node(pos).name, gid))
  else
    meta:set_string("infotext", ("ResetMarker (%s)\nGroup: (未設定)"):format(minetest.get_node(pos).name))
  end
end

local function after_place_node_common(pos, placer, itemstack, pointed_thing)
  local meta = minetest.get_meta(pos)
  meta:set_string("infotext", ("ResetMarker (%s)\nGroup: (未設定)"):format(minetest.get_node(pos).name))
end

-- ===== ノード登録 =====
minetest.register_node("reset_marker:marker1", {
  description = "Reset Marker 1",
  tiles = {"default_wood.png^[brighten"},
  groups = {unbreakable=1, not_in_creative_inventory=0},
  is_ground_content = false,
  diggable = false,
  can_dig = function() return false end,
  on_construct = on_construct_common,
  after_place_node = after_place_node_common,
  on_punch = on_punch_common,
})

minetest.register_node("reset_marker:marker2", {
  description = "Reset Marker 2",
  tiles = {"default_wood.png^[colorize:#00A2FF:60"},
  groups = {unbreakable=1, not_in_creative_inventory=0},
  is_ground_content = false,
  diggable = false,
  can_dig = function() return false end,
  on_construct = on_construct_common,
  after_place_node = after_place_node_common,
  on_punch = on_punch_common,
})

minetest.register_node("reset_marker:reset", {
  description = "Reset Node (Snapshot / Restore)",
  tiles = {"default_steel_block.png^[colorize:#FFB300:30"},
  groups = {unbreakable=1, not_in_creative_inventory=0},
  is_ground_content = false,
  diggable = false,
  can_dig = function() return false end,
  on_construct = on_construct_common,
  after_place_node = after_place_node_common,
  on_punch = on_punch_common,
})

if not minetest.registered_nodes[PICKUP_BUFFER_NODE] then
  minetest.register_node(PICKUP_BUFFER_NODE, {
    description = "Reset Marker Pickup Buffer",
    drawtype = "airlike",
    paramtype = "light",
    sunlight_propagates = true,
    walkable = false,
    pointable = true,
    diggable = false,
    buildable_to = false,
    floodable = true,
    groups = {not_in_creative_inventory = 1},
    drop = "",
    on_blast = function() end,
    selection_box = {
      type = "fixed",
      fixed = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5},
    },
    collision_box = {
      type = "fixed",
      fixed = {0, 0, 0, 0, 0, 0},
    },
  })
end

