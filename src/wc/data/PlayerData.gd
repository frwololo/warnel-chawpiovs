# Data of a Network player (not to be confused with a Hero. a single Player can play multiple heroes)
class_name PlayerData
extends Reference

var name = "Player" setget set_name, get_name
var id = 0 setget set_id, get_id
var network_id = 0 setget set_network_id, get_network_id
#this player's previous game, from their own stats (lobby info): see
#StatsManager.previous_game_lost
var previous_game_lost := false

#Getters/Setters
func _init(_name:String, _id:int, _network_id:int):
	name = _name
	id = _id
	network_id = _network_id

func set_name(a:String):
	name = a
	
func get_name():
	return name
	
func set_id(i:int):
	id = i
	
func get_id():
	return id

func set_network_id(i:int):
	network_id = i
	
func get_network_id():
	return network_id
