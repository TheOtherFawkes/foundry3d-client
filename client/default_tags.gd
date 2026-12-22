extends RefCounted
# The tags the GM starts with (asset_tags.gd), until they change something: then
# their own set is saved and this list is no longer used. General words only.
# [id, name, inside tag, colour, keywords]

const TAGS := [
	["furniture", "Furniture", "", "c98a4b", ""],
	["seats", "Seats", "furniture", "d9a066", "chair, stool, bench, throne, sofa, couch, armchair"],
	["tables", "Tables", "furniture", "b9783c", "table, tables, desk, workbench, -fork, -knife, -spoon, -plate"],
	["beds", "Beds", "furniture", "a9683a", "bed, beds, cot, hammock"],
	["shelves", "Shelves & cabinets", "furniture", "8f5a34", "shelf, shelves, bookshelf, bookcase, cupboard, cabinet, wardrobe, nightstand, drawers, rack"],

	["containers", "Containers", "", "a47551", "bag, sack, backpack, pouch, bucket, jar, basket, urn, cage, box, holder"],
	["barrels", "Barrels & crates", "containers", "94643f", "barrel, barrels, crate, crates"],
	["chests", "Chests", "containers", "b5803a", "chest, chests"],

	["decor", "Decoration", "", "c76b98", "vase, statue, bust, star, heart, snowflake, painting, mirror, -coin, -roof"],
	["cloth_decor", "Banners & rugs", "decor", "b0486e", "banner, flag, rug, carpet, curtain, tapestry"],

	["lights", "Lights", "", "f2b134", "torch, candle, candles, candlestick, chandelier, lantern, lamp, brazier, campfire, fireplace"],

	["kitchen", "Kitchen", "", "8fa3ad", "stove, oven"],
	["tableware", "Tableware", "kitchen", "a9bcc6", "plate, bowl, mug, cup, chalice, goblet, fork, knife, spoon, chopsticks"],
	["cookware", "Pots & pans", "kitchen", "6f858f", "pot, pots, pan, cauldron, kettle"],

	["food", "Food & drink", "", "e0623c", "food, -fork, -knife, -spoon, -plate, -chopsticks, -pan, -cooking pot, -animals"],
	["fruit_veg", "Fruit & vegetables", "food", "7fb23f", "apple, apples, avocado, banana, broccoli, carrot, coconut, eggplant, lettuce, orange, pepper, pumpkin, tomato, turnip, mushroom sliced, corn, potato, onion, cabbage, grapes, berries"],
	["meat_fish", "Meat, fish & eggs", "food", "c0463a", "bacon, chicken leg, fish, egg, sashimi, sausage, steak, burger patty, tentacle, meat, ham, -bone, -monsters"],
	["bread_sweets", "Bread & sweets", "food", "d9a441", "bread, croissant, cupcake, donut, pancake, pancakes, waffle, chocolate, ice cream, popsicle, cake, pie, cheese, peanut butter, burger bread, hotdog bun"],
	["meals", "Meals", "food", "cf7a30", "burger, cheeseburger, hotdog, corndog, pizza, fries, sushi, soup, stew, -patty, -bread, -bun"],
	["drinks", "Drinks & sauces", "food", "9c4a7a", "soda, wine, beer, ale, ketchup, mustard, mayo, sauce, bottle"],
	["modern_food", "Modern food", "food", "7d8791", "burger, cheeseburger, hotdog, corndog, pizza, fries, sushi, sashimi, soda, ketchup, mustard, mayo, popsicle, ice cream, donut, cupcake, peanut butter, chocolate bar, soy sauce, chopsticks"],

	["books", "Books & scrolls", "", "7a5fb0", "book, books, scroll, scrolls, parchment, paper, rollofpaper, map, letter, bookshelf, bookcase"],
	["bottles", "Potions & bottles", "", "4fa88f", "potion, potion*, bottle, bottles, vial, flask"],

	["treasure", "Treasure", "", "e3c13c", "treasure, loot, crown, ingot, ingots, chalice"],
	["coins", "Coins & gold", "treasure", "f0d050", "coin, coins, gold ingots, ingots"],
	["jewellery", "Jewellery", "treasure", "d59ae0", "ring, necklace, crown, amulet, bracelet"],
	["gems", "Gems & crystals", "treasure", "4cc3d9", "gem, gems, crystal, crystals, mineral, diamond, ruby"],
	["keys", "Keys & locks", "", "b8a15a", "key, keys, padlock, lock"],

	["weapons", "Weapons", "", "9aa1a8", "weapon, whip, mace, flail, -stand"],
	["swords", "Swords & daggers", "weapons", "b4bcc4", "sword, dagger, claymore, rapier, katana"],
	["axes", "Axes & hammers", "weapons", "868d94", "axe, hammer, pickaxe"],
	["bows", "Bows & arrows", "weapons", "a08a5c", "bow, crossbow, arrow, dart, quiver"],
	["polearms", "Staffs, spears & scythes", "weapons", "8a7a9c", "staff, spear, scythe, halberd, lance, trident, wand"],
	["armour", "Armour & shields", "", "6d7f99", "armor, armour, shield, helmet, helm, glove, gloves, boots, gauntlet"],

	["tools", "Tools & workshop", "", "7d6b52", "anvil, whetstone, workbench, pickaxe, dummy, weapon stand, rope, chain, tool, tools, ladder, shovel, saw, nails, hammer small"],

	["nature", "Nature", "", "5a9a48", "lilypad"],
	["trees", "Trees", "nature", "3f8a3f", "tree, trees, oak, -stump, -texture"],
	["birches", "Birches", "trees", "b7c59a", "birch, -texture"],
	["pines", "Pines", "trees", "2f6f4f", "pine, fir, spruce, -texture"],
	["palms", "Palms", "trees", "8fb040", "palm, -texture"],
	["willows", "Willows", "trees", "6f9a5a", "willow, -texture"],
	["maples", "Maples", "trees", "c8562e", "maple, -texture"],
	["dead_trees", "Dead trees", "trees", "857565", "dead, -texture"],
	["bushes", "Bushes", "nature", "4f9a5f", "bush, bushes, hedge, shrub"],
	["flowers", "Flowers", "nature", "e07fb0", "flower, flowers, petal, petals"],
	["small_plants", "Grass & small plants", "nature", "7dbb52", "grass, fern, plant, clover, vine, vines, cactus, reed, -texture"],
	["crops", "Crops", "nature", "d8c04a", "corn, wheat, pumpkin, hay"],
	["mushrooms", "Mushrooms", "nature", "c78f6a", "mushroom, mushrooms, -sliced, -king, -monsters"],
	["stumps", "Logs & stumps", "nature", "8a6238", "stump, wood log, branch, driftwood"],
	["rocks", "Rocks", "nature", "8b8f8c", "rock, rocks, boulder, stalagmite, stalactite, cave column, pebble, pebbles, -path, -texture"],
	["caves", "Caves", "nature", "7a736b", "stalagmite, stalactite, cave column, boulder, -texture"],
	["paths", "Path stones", "nature", "a5a190", "path, -texture"],

	["season", "Season & climate", "", "6fb7d6", ""],
	["snow", "Snow & ice", "season", "cfeaf5", "snow, snowy, ice, frozen, snowflake, icicle, yeti, -cream"],
	["autumn", "Autumn", "season", "d9822b", "autumn, fall, maple, pumpkin"],
	["desert", "Desert & tropics", "season", "dcb35c", "desert, cactus, palm, coconut, dune"],
	["spooky", "Spooky", "season", "6b5b7b", "dead, skull, bone, coffin, gravestone, ghost, fish bone, spider, bat, tomb, -food, -coin"],

	["creatures", "Creatures", "", "b5533c", ""],
	["animals", "Animals", "creatures", "c08552", "animal, animals, cow, horse, llama, pig, pug, sheep, zebra, frog, rat, snake, spider, wasp, cat, dog, chicken, bunny, fish, pigeon, wolf, bear, bird, birb, -food, -leg, -bone"],
	["monsters", "Monsters", "creatures", "8c3b52", "monster, monsters, enemy, imp, goblin, demon, dragon, orc, troll, skeleton, zombie"],

	["building", "Building parts", "", "b08968", "support, supports, balcony, prop brick, pillar, column, -cave column"],
	["walls", "Walls", "building", "c4a882", "wall, -lantern, -texture"],
	["corners", "Corners & beams", "building", "a88b63", "corner, hole cover, roof log, support, supports, -texture"],
	["floors", "Floors", "building", "9c8260", "floor, -texture"],
	["roofs", "Roofs & chimneys", "building", "b5593f", "roof, overhang, chimney, dormer, -texture"],
	["doors", "Doors & windows", "building", "8a6a4a", "door, doorway, window, shutters, arch, gate, -shelf, -texture"],
	["stairs", "Stairs", "building", "93836f", "stair, stairs, steps, -hole"],

	["outdoors", "Village & yard", "", "93a85a", "wagon, cart, stall, well, signpost, campfire, farm crate, tent, boat"],
	["fences", "Fences & borders", "outdoors", "7f8f56", "fence, border, railing"],
	["graves", "Graves & altars", "", "726a80", "coffin, gravestone, altar, tomb, skull, bone, -coin, -food, -monsters"],

	["surfaces", "Surfaces", "", "9b8f86", ""],
	["s_brick", "Brick", "surfaces", "b5573f", "brick, bricks, -object"],
	["s_stone", "Stone & rock", "surfaces", "8d8f94", "stone, rock, rocks, flagstones, cobble, cobblestones, marble, granite, concrete, uneven brick, -object"],
	["s_wood", "Wood", "surfaces", "a87542", "wood, planks, plank, bark, trunk, -object"],
	["s_bark", "Bark", "s_wood", "7c5534", "bark, trunk, -object"],
	["s_metal", "Metal", "surfaces", "8797a5", "metal, iron, steel, copper, -object"],
	["s_plaster", "Plaster & walls", "surfaces", "d8c9a8", "plaster, wall, stucco, wallpaper, -object"],
	["s_tiles", "Floors & tiles", "surfaces", "7e95a8", "tile, tiles, floor, flagstones, cobblestones, marble, path rocks, planks, -round tiles, -object"],
	["s_roof", "Roof", "surfaces", "c0603c", "roof, round tiles, straw, shingles, thatch, -object"],
	["s_ground", "Ground", "surfaces", "7d9a4c", "dirt, mud, grass, sand, leaves, moss, mossy, gravel, soil, path rocks, desert, -object"],
	["s_cloth", "Cloth & straw", "surfaces", "b56b9a", "cloth, fabric, leather, straw, carpet, -object"],
	["s_water", "Water", "surfaces", "4a90c4", "water, lava, ice, -object"],
	["s_overgrown", "Overgrown", "surfaces", "5d8a4a", "moss, mossy, overgrown, vine, -object"],

	["stickers", "Stickers", "", "e58fb0", "sticker, stickers, decal, decals, stain, stains, splatter, splat, smear, rune, runes, sign, symbol, symbols, graffiti, poster, posters, footprint, footprints, handprint, handprints, -object"],

	["horror", "Horror", "", "7a1f2b", "horror, -object"],
	["h_stains", "Stains", "horror", "a02c34", "stain, stains"],
	["h_blood", "Blood & flesh", "horror", "c0202a", "blood, bloody, flesh, gore"],
	["h_rust", "Rust", "horror", "b5622a", "rust, rusty, rusted"],
	["h_peeling", "Peeling & cracked", "horror", "9a8f7a", "peeling, cracked, crack"],
	["h_mould", "Mould & dirt", "horror", "6b7a3a", "mould, mold, grime, dirty, slime"],
	["h_grates", "Grates & bars", "horror", "5f6b75", "grate, grille, bars, mesh, wire"],
]
