"""Tests for scripts/build-sources.py, on made-up rows. usage: python3 tests/test_build_sources.py"""

import importlib.util
import pathlib
import sys
import tempfile
import unittest
from typing import Any
from unittest import mock

sys.dont_write_bytecode = True  # no __pycache__ beside the script
SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "scripts" / "build-sources.py"
spec = importlib.util.spec_from_file_location("build_sources", SCRIPT)
assert spec and spec.loader
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)

# Recipe 100 is taught by item 10 or trainer spell 200; recipe 101 by nothing.
ITEMS: dict[int, set[int]] = {10: {100}}
SPELLS: dict[int, set[int]] = {100: {100}, 101: {101}, 200: {100}}


def at(ui_map: int) -> list[dict[str, Any]]:
    return [{"instance": 0, "uiMap": ui_map}]


def loot(**sources: int) -> dict[str, Any]:
    """npc_5=1 is one drop of item 10 from npc:5; npc_5_group is the same creature's group loot."""
    keys = {name: name.replace("_group", "|group").replace("_", ":") for name in sources}
    return {
        "loot": {"sources": {keys[n]: {"items": {"10": {"drops": d}}, "positions": at(1429)} for n, d in sources.items()}},
        "creature_details.enUS": {"creatures": {"5": {"name": "Grizzle"}, "6": {"name": "Gnash"}}},
        "object_details.enUS": {"objects": {"7": {"name": "Old Chest"}, "8": {}}},
    }


def collect(recording: dict[str, Any], extra: list[dict[str, str]] | None = None) -> tuple[list[Any], dict[int, Any]]:
    places, recipes = build.collect([recording], ITEMS, SPELLS, {}, extra or [])
    return places, recipes


def extra_row(**cells: str) -> dict[str, str]:
    return {"recipe": "100", "kind": "", "name": "", "map": "", "side": "", "note": ""} | cells


class Teaching(unittest.TestCase):
    EFFECTS = [{"SpellID": "200", "Effect": "36", "EffectTriggerSpell": "100"}]

    def test_item_that_teaches_through_a_spell(self) -> None:
        items, spells = build.teaching(
            self.EFFECTS,
            [{"ID": "1", "SpellID": "200", "TriggerType": "0"}],
            [{"ItemID": "10", "ItemEffectID": "1"}],
            {100, 101},
        )
        self.assertEqual(items, {10: {100}})
        self.assertEqual(spells, {100: {100}, 101: {101}, 200: {100}})

    def test_item_that_teaches_directly(self) -> None:
        rows = [{"ID": "1", "SpellID": "101", "TriggerType": "6"}, {"ID": "2", "SpellID": "100", "TriggerType": "0"}]
        links = [{"ItemID": "11", "ItemEffectID": "1"}, {"ItemID": "12", "ItemEffectID": "2"}]
        items, _ = build.teaching([], rows, links, {100, 101})
        self.assertEqual(items, {11: {101}})  # item 12 casts the recipe, it doesn't teach it


class Collect(unittest.TestCase):
    def test_trainer_vendor_quest_reward(self) -> None:
        places, recipes = collect(
            {
                "trainers": {"trainers": {"1": {"services": {"200": {}}}}},
                "vendors": {"vendors": {"2": {"entries": {"item:10": {"itemId": 10}, "currency:1": {}}}}},
                "npcs": {"npcs": {"1": {"side": "Horde", "positions": at(1454)}, "2": {"positions": at(1419)}}},
                "creature_details.enUS": {"creatures": {"1": {"name": "Tam"}, "2": {"name": "Nina"}}},
                "quests.enUS": {"quests": {"9": {"title": "Pain", "rewards": {"choices": [{"itemId": 10}]}}}},
            }
        )
        recipe = recipes[100]
        self.assertEqual([places[i - 1] for i in recipe["trainers"]], [("Tam", 1454, "Horde")])
        self.assertEqual([places[i - 1] for i in recipe["vendors"]], [("Nina", 1419, "")])
        self.assertEqual([places[i - 1] for i in recipe["quests"]], [("Pain", 0, "")])
        self.assertEqual(recipe["item"], 10)
        self.assertNotIn(101, recipes)

    def test_trainers_in_capitals_come_first(self) -> None:
        npcs = {"1": {"positions": at(1411)}, "2": {"positions": at(1455)}, "3": {"positions": at(1453)}}
        places, recipes = collect(
            {"trainers": {"trainers": {i: {"services": {"100": {}}} for i in npcs}}, "npcs": {"npcs": npcs}}
        )
        self.assertEqual([places[i - 1][1] for i in recipes[100]["trainers"]], [1453, 1455, 1411])

    def test_unnamed_vendor_is_skipped(self) -> None:
        _, recipes = collect({"vendors": {"vendors": {"2": {"entries": {"item:10": {"itemId": 10}}}}}})
        self.assertEqual(recipes[100], {"item": 10})

    def test_trainer_or_vendor_with_nothing_listed(self) -> None:
        _, recipes = collect({"trainers": {"trainers": {"1": {}}}, "vendors": {"vendors": {"2": {}}}})
        self.assertEqual(recipes[100], {"item": 10})

    def test_quest_objective_is_not_a_reward(self) -> None:
        quest = {"title": "Pain", "objectives": [{"objectId": 10, "itemId": 10}], "rewards": {"items": [{"itemId": 99}]}}
        _, recipes = collect({"quests.enUS": {"quests": {"9": quest}}})
        self.assertNotIn("quests", recipes[100])

    def test_quest_side_comes_from_its_races(self) -> None:
        sides = {"55155555b1354c4d": "Alliance", "0000000000000010": "Horde", "0000000200000000": "Horde"}
        sides |= {"ffffffffffffffff": "", "0000000100000055": "", "0000000000000000": ""}
        for mask, side in sides.items():
            quest = {"title": "Pain", "raceMask": mask, "rewards": {"items": [{"itemId": 10}]}}
            places, recipes = collect({"quests.enUS": {"quests": {"9": quest}}})
            self.assertEqual(places[recipes[100]["quests"][0] - 1], ("Pain", 0, side), mask)

    def test_group_loot_adds_up(self) -> None:
        places, recipes = collect(loot(npc_5=1, npc_5_group=1))
        self.assertEqual(places[recipes[100]["drop"] - 1], ("Grizzle", 1429, ""))
        self.assertNotIn("once", recipes[100])

    def test_single_drop_is_once(self) -> None:
        _, recipes = collect(loot(npc_5=1))
        self.assertIs(recipes[100]["once"], True)

    def test_most_recorded_drop_is_named(self) -> None:
        places, recipes = collect(loot(npc_5=1, npc_6=3))
        self.assertEqual(places[recipes[100]["drop"] - 1][0], "Gnash")

    def test_chest_is_a_drop_and_a_nameless_one_is_not(self) -> None:
        places, recipes = collect(loot(object_7=1, object_8=5))
        self.assertEqual(places[recipes[100]["drop"] - 1][0], "Old Chest")

    def test_fishing_and_item_sources_are_skipped(self) -> None:
        _, recipes = collect(loot(fishing_5=4, item_5=4))
        self.assertEqual(recipes[100], {"item": 10})

    def test_extra_fills_a_gap(self) -> None:
        rows = [extra_row(kind="vendor", name="Nina", map="1419", side="Alliance"), extra_row(kind="vendor", name="Durelle")]
        places, recipes = collect({}, rows)
        self.assertEqual([places[i - 1] for i in recipes[100]["vendors"]], [("Nina", 1419, "Alliance"), ("Durelle", 0, "")])

    def test_recorded_beats_extra(self) -> None:
        trainer = {"trainers": {"trainers": {"1": {"services": {"100": {}}}}}}
        for recording, kind in ((trainer, "trainers"), (loot(npc_5=2), "drop")):
            _, recipes = collect(recording, [extra_row(kind="vendor", name="Nina"), extra_row(kind="world")])
            self.assertEqual(set(recipes[100]), {"item", kind})

    def test_extra_trainer_fills_a_missing_side(self) -> None:
        recording = {
            "trainers": {"trainers": {"1": {"services": {"200": {}}}}},
            "npcs": {"npcs": {"1": {"side": "Horde"}}},
        }
        rows = [
            extra_row(kind="trainer", name="Narj", map="1417", side="Alliance"),
            extra_row(kind="trainer", name="Slagg", map="1417", side="Horde"),
            extra_row(kind="vendor", name="Nina", side="Alliance"),
        ]
        places, recipes = collect(recording, rows)
        self.assertEqual([places[i - 1] for i in recipes[100]["trainers"]], [("", 0, "Horde"), ("Narj", 1417, "Alliance")])
        self.assertNotIn("vendors", recipes[100])

    def test_extra_vendors_fill_a_missing_side(self) -> None:
        recording = {
            "vendors": {"vendors": {"2": {"entries": {"item:10": {"itemId": 10}}}}},
            "npcs": {"npcs": {"2": {"side": "Alliance"}}},
            "creature_details.enUS": {"creatures": {"2": {"name": "Nina"}}},
        }
        rows = [
            extra_row(kind="vendor", name="Nina", side="Alliance"),
            extra_row(kind="vendor", name="Durelle", map="1413", side="Horde"),
            extra_row(kind="vendor", name="Jeeda", side="Horde"),
        ]
        places, recipes = collect(recording, rows)
        self.assertEqual(
            [places[i - 1] for i in recipes[100]["vendors"]],
            [("Nina", 0, "Alliance"), ("Durelle", 1413, "Horde"), ("Jeeda", 0, "Horde")],
        )

    def test_extra_beats_a_drop_seen_once(self) -> None:
        places, recipes = collect(loot(npc_5=1), [extra_row(kind="drop", name="Gnash")])
        self.assertEqual(places[recipes[100]["drop"] - 1], ("Gnash", 0, ""))
        self.assertNotIn("once", recipes[100])

    def test_extra_profession(self) -> None:
        _, recipes = collect({}, [extra_row(recipe="101", kind="profession", map="171")])
        self.assertEqual(recipes[101], {"line": 171})

    def test_extra_world_drop(self) -> None:
        _, recipes = collect(loot(npc_5=1), [extra_row(kind="world")])
        self.assertEqual(recipes[100], {"item": 10, "world": True})

    def test_extra_with_unknown_kind_or_recipe_stops(self) -> None:
        good = extra_row(kind="quest", name="Pain")
        for bad in (extra_row(kind="gift"), extra_row(kind="quest", recipe="5"), extra_row(kind="quest", recipe="x")):
            with self.assertRaises(SystemExit) as stopped:
                collect({}, [good, bad])
            self.assertIn("line 3", str(stopped.exception))


class Write(unittest.TestCase):
    def test_render(self) -> None:
        text = build.render([('Gub"ber', 12, "")], {100: {"item": 10, "quests": [2, 3], "drop": 1, "once": True}}, "1.2.3.4")
        self.assertIn('\t{ "Gub\\"ber", 12, "" },\n', text)
        self.assertIn('\t[100] = { item = 10, quests = { 2, 3 }, drop = 1, once = true },\n', text)
        self.assertIn("Efficient Games (https://efficient.games), CC BY 4.0", text)
        self.assertIn("Warcraft Wiki (https://warcraft.wiki.gg), CC BY-SA 4.0", text)
        self.assertIn("1.2.3.4", text)

    def test_failed_download_keeps_the_old_file(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            out = pathlib.Path(folder) / "Data.lua"
            out.write_text("old", encoding="utf-8")
            with mock.patch.object(build, "OUT", out), mock.patch.object(build, "download", side_effect=OSError("down")):
                with self.assertRaises(OSError):
                    build.main("1.60.1.71346")
            self.assertEqual(out.read_text(encoding="utf-8"), "old")

    def test_nothing_recorded_keeps_the_old_file(self) -> None:
        index = '{"products": {"wowf": {"1.60.1.70205": ["loot"], "1.60.1.70800": ["hotfixes.enUS"]}}}'

        def fake(url: str) -> str:
            return index if url.endswith("index.json") else "ID\n"

        for number in ("1.60.1.70205", "1.60.1.70800"):  # from before the launch; with none of the files we read
            with tempfile.TemporaryDirectory() as folder:
                out = pathlib.Path(folder) / "Data.lua"
                out.write_text("old", encoding="utf-8")
                with mock.patch.object(build, "OUT", out), mock.patch.object(build, "download", side_effect=fake):
                    with self.assertRaises(SystemExit):
                        build.main(number)
                self.assertEqual(out.read_text(encoding="utf-8"), "old")

    def test_unknown_build_names_the_newest(self) -> None:
        index = '{"products": {"wowf": {"1.60.1.70790": [], "1.60.1.71346": []}}}'
        with mock.patch.object(build, "download", return_value=index), self.assertRaises(SystemExit) as stopped:
            build.main("1.60.1.99999")
        self.assertIn("1.60.1.71346", str(stopped.exception))


if __name__ == "__main__":
    unittest.main()
