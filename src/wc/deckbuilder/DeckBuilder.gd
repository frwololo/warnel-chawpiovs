# warning-ignore-all:RETURN_VALUE_DISCARDED

#Deck actions shared by the deck editor (DeckManagement) and the lobby
#(HeroDeckSelect), as static functions:
#	var dialog = DeckBuilder.ask_delete_deck(self, deck_id)
#	dialog.connect("deck_deleted", self, "_on_deck_deleted")
#Decks are cfc.deck_definitions, by id.
extends Reference

#"Delete Deck?": deletes the deck when confirmed, then emits deck_deleted.
#Freed once closed
class DeleteDeckDialog extends ConfirmationDialog:
	signal deck_deleted(deck_id)

	var deck_id

	func _init(_deck_id):
		deck_id = _deck_id
		connect("confirmed", self, "_on_confirmed")
		connect("popup_hide", self, "queue_free")

	func _on_confirmed():
		if delete_deck(deck_id):
			emit_signal("deck_deleted", deck_id)

	#the same as the static one below (an inner class cannot call its
	#outer script's static functions)
	static func delete_deck(_deck_id) -> bool:
		var deck_data = cfc.deck_definitions.get(_deck_id, {})
		var filepath = deck_data.get("filepath", "") if typeof(deck_data) == TYPE_DICTIONARY else ""
		if !filepath:
			return false
		var dir = Directory.new()
		if dir.file_exists(filepath):
			dir.remove(filepath)
		cfc.remove_one_deck(_deck_id)
		return true

#asks whether to delete the deck (its name, and whether it is a default
#deck, recreated at startup). The dialog is added to parent and shown; it
#emits deck_deleted(deck_id) once the deck is deleted. null if there is no
#such deck
static func ask_delete_deck(parent: Node, deck_id) -> ConfirmationDialog:
	var deck_data = cfc.deck_definitions.get(deck_id, {})
	if !deck_id or !deck_data:
		return null
	var dialog = DeleteDeckDialog.new(deck_id)
	dialog.window_title = TranslationServer.translate("TITLE_DELETE_DECK")
	var text = TranslationServer.translate("MSG_DELETE_DECK").format({"name": deck_data.get("name", "")})
	if cfc.res_deck_ids.has(deck_id):
		text += "\n" + TranslationServer.translate("MSG_DEFAULT_DECK_NOTE")
	else:
		text += " " + TranslationServer.translate("MSG_CANT_BE_UNDONE")
	dialog.set_text(text)
	parent.add_child(dialog)
	dialog.popup_centered()
	return dialog

#deletes the deck: its file, and its entry in cfc.deck_definitions. false
#if it has no file
static func delete_deck(deck_id) -> bool:
	return DeleteDeckDialog.delete_deck(deck_id)
