#A save's details (SaveDetails) in a panel of their own, placed in a scene by
#hand: the multiplayer lobby shows the current game's while CONTINUE is
#hovered or focused. The layout is in SaveDetailsPanel.tscn.
extends PanelContainer

func show_save(meta: Dictionary, thumbnail_path := "") -> void:
	get_node("%Details").show_save(meta, thumbnail_path)
