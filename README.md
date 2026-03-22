# reset_stage

A stage reset mod for Luanti (formerly Minetest).

This mod allows you to save a selected area and restore it instantly with a single click.
Designed for educational use, puzzle maps, and interactive builds.

---

## ✨ Features

* Define an area using two markers
* Save a snapshot of the area
* Restore it instantly with one click

Includes full node data, including metadata (inventories, states, etc.).

---

## 🎮 Usage

### 1. Place Nodes

Place the following nodes:

* `reset_marker:marker1`
* `reset_marker:marker2`
* `reset_marker:reset`

---

### 2. Set Group ID

Open the config with **Shift + Left Click**

* Use alphanumeric characters, `-`, `_`
* Set the same Group ID on all three nodes

---

### 3. Save Snapshot

1. Place marker1 and marker2
2. Open the reset node config
3. Click **Save (Snapshot)**

---

### 4. Restore

* Left click the reset node

👉 The area will be restored to the saved state

---

## 🧠 Controls

| Action                    | Function                  |
| ------------------------- | ------------------------- |
| Left Click                | Restore (reset node only) |
| Shift + Left Click        | Open config               |
| Shift + AUX1 + Left Click | Pick up node              |

---

## ⚙️ Specification

* Area is defined by marker1 and marker2
* Data is stored using mod storage
* Includes node metadata (inventories, etc.)
* Has a safety limit for maximum area size
* Nodes are unbreakable (pickup only)

---

## 📦 Installation

1. Place this mod in your `mods` folder
2. Enable it in your world

```txt
load_mod_reset_marker = true
```

---

## 🔗 Dependencies

```txt
default
```

---

## 📜 License

MIT License

---

## 🙌 Author

Rainy428

---

## 💬 Notes

Originally created for educational environments,
but also useful for puzzle maps, escape games, and automation testing.
