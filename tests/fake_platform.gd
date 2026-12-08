extends Node
## A stand-in for the platform's API on this machine, so tests can sign in, read and write
## without an account: it answers each GraphQL operation with what a test put in
## [member answers], and keeps what it was sent in [member requests].

const TOKEN := "fake-session-token"

## Operation name to its answer: a value, or a [Callable] that takes the variables and returns
## one. [method refusal] makes a failing one. An operation missing here is refused as UNEXPECTED.
var answers := {
	"Login": {"token": TOKEN, "gameTokenId": "1", "user": {"userId": "7", "email": "dev@example.com", "gamertag": "Dev"}},
	"Logout": true,
	"MintAppToken": func(variables: Dictionary) -> Dictionary:
		return {"token": "fake-app-token", "gameTokenId": "2", "userId": "7", "appId": variables.input.appId, "expiresAt": ""},
}
## Every request in order: [code]{operation, variables, authorization}[/code].
var requests: Array[Dictionary] = []
## How long an answer takes after its request.
var latency_msec := 0
var url: String:
	get: return "http://127.0.0.1:%d" % _server.get_local_port()

var _server := TCPServer.new()
var _connections: Array[StreamPeerTCP] = []
## What each connection has sent of its current request, by index in [member _connections].
var _received: Array[PackedByteArray] = []
## Not sent yet: [code]{connection, response, asked_msec}[/code] each.
var _responses: Array[Dictionary] = []


## An answer that refuses with the platform's error [param code].
static func refusal(code: String, message := "") -> Dictionary:
	return {"refused_with": code, "message": message}


func _init() -> void:
	_server.listen(0, "127.0.0.1")


func _process(_delta: float) -> void:
	while _server.is_connection_available():
		_connections.append(_server.take_connection())
		_received.append(PackedByteArray())
	for i in _connections.size():
		_connections[i].poll()
		if _connections[i].get_status() != StreamPeerTCP.STATUS_CONNECTED:
			continue
		var available := _connections[i].get_available_bytes()
		if available > 0:
			_received[i].append_array(_connections[i].get_data(available)[1])
			_answer_complete_request(i)
	var is_due := func(entry: Dictionary) -> bool: return Time.get_ticks_msec() - entry.asked_msec >= latency_msec
	for entry: Dictionary in _responses.filter(is_due):
		_responses.erase(entry)
		_send(entry.connection, entry.response)


## The operations sent so far, in order.
func operations() -> Array:
	return requests.map(func(request: Dictionary) -> String: return request.operation)


## The variables of the last [param operation] sent; null when it was not.
func variables_of(operation: String) -> Variant:
	for i in range(requests.size() - 1, -1, -1):
		if requests[i].operation == operation:
			return requests[i].variables
	return null


func _answer_complete_request(index: int) -> void:
	var text := _received[index].get_string_from_utf8()
	var header_end := text.find("\r\n\r\n")
	if header_end < 0:
		return
	var headers := text.left(header_end)
	var body_start := headers.to_utf8_buffer().size() + 4
	if "expect: 100-continue" in headers.to_lower() and _received[index].size() == body_start:
		_connections[index].put_data("HTTP/1.1 100 Continue\r\n\r\n".to_utf8_buffer())
		return
	var body_size := _header(headers, "content-length").to_int()
	if _received[index].size() < body_start + body_size:
		return

	var body: Dictionary = JSON.parse_string(_received[index].slice(body_start, body_start + body_size).get_string_from_utf8())
	_received[index] = PackedByteArray()
	var response := JSON.stringify(_response_to(body, _header(headers, "authorization"))).to_utf8_buffer()
	_responses.append({"connection": _connections[index], "response": response, "asked_msec": Time.get_ticks_msec()})


func _send(connection: StreamPeerTCP, response: PackedByteArray) -> void:
	connection.put_data(("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n" % response.size()).to_utf8_buffer())
	connection.put_data(response)


func _response_to(body: Dictionary, authorization: String) -> Dictionary:
	var operation := RegEx.create_from_string("(?:query|mutation)\\s+(\\w+)").search(body.query).get_string(1)
	var variables: Dictionary = body.get("variables") if body.get("variables") is Dictionary else {}
	requests.append({"operation": operation, "variables": variables, "authorization": authorization})

	var answer: Variant = answers.get(operation, refusal("UNEXPECTED", "No answer for %s." % operation))
	if answer is Callable:
		answer = answer.call(variables)
	if answer is Dictionary and answer.has("refused_with"):
		return {"data": null, "errors": [{"message": answer.message, "extensions": {"code": answer.refused_with}}]}
	return {"data": {"answer": answer}}


func _header(headers: String, header_name: String) -> String:
	for line in headers.split("\r\n"):
		if line.to_lower().begins_with(header_name + ":"):
			return line.substr(header_name.length() + 1).strip_edges()
	return ""
