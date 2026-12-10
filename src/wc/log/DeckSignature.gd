# warning-ignore-all:RETURN_VALUE_DISCARDED

#A deck's signature: the same for two decks with the same cards, whatever
#their order or deck id; a deck changed by one card gets a new one (design
#doc: "Game log, stats and replay", Local stats).
#
#Each card id, the hero's included, is replaced by its original (a reprint
#names it in duplicate_of_code: cfc.duplicates); the cards are listed as
#"id:quantity", sorted, and the signature is the MD5 of that list.
extends Reference

#the card a reprint is a duplicate of (followed to the first printing), the
#card itself otherwise. duplicates: card id -> the id it duplicates
static func original_id(card_id: String, duplicates: Dictionary) -> String:
	var result = card_id
	var guard = 0
	while duplicates.has(result) and duplicates[result] != result and guard < 10:
		result = str(duplicates[result])
		guard += 1
	return result

#slots: card id -> quantity (a deck's "slots"), with each id replaced by its
#original (quantities of a card and its reprints added up)
static func original_slots(slots: Dictionary, duplicates: Dictionary) -> Dictionary:
	var result = {}
	for card_id in slots:
		var original = original_id(str(card_id), duplicates)
		result[original] = int(result.get(original, 0)) + int(slots[card_id])
	return result

#hero_code: the deck's hero identity card. duplicates: cfc.duplicates
static func compute(slots: Dictionary, hero_code: String, duplicates: Dictionary) -> String:
	var cards = original_slots(slots, duplicates)
	var lines = []
	for card_id in cards:
		if int(cards[card_id]) > 0:
			lines.append(card_id + ":" + str(int(cards[card_id])))
	lines.sort()
	var hero = original_id(hero_code, duplicates)
	return ("hero:" + hero + "," + PoolStringArray(lines).join(",")).md5_text()
