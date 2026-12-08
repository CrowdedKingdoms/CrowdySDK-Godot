@tool
extends RefCounted
## Waits for a browser to come back from a sign-in page: a one-request web server on this
## machine only, whose address is given to the platform as the page to return to.
##
## The owner calls [method poll] every frame.

## A browser came back with these query parameters, decoded.
signal returned(parameters: Dictionary)

const _PATH := "/callback"
const _PAGE := "<!doctype html><title>Crowdy Studio</title><p>You can close this page and go back to Godot."
const _MAX_REQUEST := 16384

## Where the browser has to return to; empty when no port could be opened.
var address: String

var _server := TCPServer.new()
var _connection: StreamPeerTCP
var _request := PackedByteArray()


func _init() -> void:
	if _server.listen(0, "127.0.0.1") == OK:
		address = "http://127.0.0.1:%d%s" % [_server.get_local_port(), _PATH]


func poll() -> void:
	# One browser connection at a time: the next waits in the server's queue.
	if not _connection and _server.is_connection_available():
		_connection = _server.take_connection()
		_request.clear()
	if not _connection:
		return
	_connection.poll()
	if _connection.get_status() != StreamPeerTCP.STATUS_CONNECTED or _request.size() > _MAX_REQUEST:
		_connection = null
		return
	var available := _connection.get_available_bytes()
	if available > 0:
		_request.append_array(_connection.get_data(available)[1])
	var text := _request.get_string_from_utf8()
	if "\r\n\r\n" in text:
		_answer(text.get_slice("\r\n", 0))


## The decoded query parameters of [param url].
static func parameters_of(url: String) -> Dictionary:
	var parameters := {}
	for pair in url.get_slice("#", 0).get_slice("?", 1).split("&", false):
		if "=" in pair:
			parameters[pair.get_slice("=", 0).uri_decode()] = pair.substr(pair.find("=") + 1).uri_decode()
	return parameters


func _answer(request_line: String) -> void:
	# "GET /callback?token=... HTTP/1.1"; browsers also ask for /favicon.ico.
	var target := request_line.get_slice(" ", 1)
	var is_callback := target.get_slice("?", 0) == _PATH
	var page := _PAGE if is_callback else ""
	_connection.put_data(("HTTP/1.1 %s\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [
			"200 OK" if is_callback else "404 Not Found", page.length(), page]).to_utf8_buffer())
	_connection.disconnect_from_host()
	_connection = null
	if is_callback:
		returned.emit(parameters_of(target))
