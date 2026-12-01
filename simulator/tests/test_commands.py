import pytest

from cnc_sim.commands import Action, CommandError, parse_command
from cnc_sim.topics import Topics


@pytest.mark.parametrize(
    "payload, action, value, cmd_id",
    [
        (b'{"id":"a1","action":"start"}', Action.START, None, "a1"),
        ('{"action":"stop"}', Action.STOP, None, None),
        (b'{"id":"a2","action":"set_rpm","value":8000}', Action.SET_RPM, 8000.0, "a2"),
        (b'{"id":7,"action":"set_rpm","value":1234.5}', Action.SET_RPM, 1234.5, "7"),
        (b'{"id":"x","action":"reset"}', Action.RESET, None, "x"),
    ],
)
def test_parse_valid(payload, action, value, cmd_id):
    cmd = parse_command(payload)
    assert cmd.action is action
    assert cmd.value == value
    assert cmd.id == cmd_id


@pytest.mark.parametrize(
    "payload, code",
    [
        (b"not json", "INVALID_JSON"),
        (b"\xff\xfe", "INVALID_JSON"),
        (b"", "INVALID_JSON"),
        (b"[1,2]", "INVALID_PAYLOAD"),
        (b'"start"', "INVALID_PAYLOAD"),
        (b'{"id":{"a":1},"action":"start"}', "INVALID_PAYLOAD"),
        (b'{"action":"jump"}', "UNKNOWN_ACTION"),
        (b'{"id":"a"}', "UNKNOWN_ACTION"),
        (b'{"action":"set_rpm"}', "INVALID_VALUE"),
        (b'{"action":"set_rpm","value":"8000"}', "INVALID_VALUE"),
        (b'{"action":"set_rpm","value":true}', "INVALID_VALUE"),
        (b'{"action":"set_rpm","value":NaN}', "INVALID_VALUE"),
        (b'{"action":"set_rpm","value":Infinity}', "INVALID_VALUE"),
    ],
)
def test_parse_invalid(payload, code):
    with pytest.raises(CommandError) as exc:
        parse_command(payload)
    assert exc.value.code == code


def test_error_keeps_command_id_for_ack():
    with pytest.raises(CommandError) as exc:
        parse_command(b'{"id":"keep-me","action":"fly"}')
    assert exc.value.cmd_id == "keep-me"


def test_topics():
    t = Topics("cnc-01")
    assert t.cmd == "sim/cnc/cnc-01/cmd"
    assert t.ack == "sim/cnc/cnc-01/ack"
    assert t.state == "sim/cnc/cnc-01/state"
    assert t.telemetry == "sim/cnc/cnc-01/telemetry"
    assert t.online == "sim/cnc/cnc-01/online"


@pytest.mark.parametrize("bad", ["", "a/b", "cnc+1", "#", "공작기계", "x" * 65])
def test_topics_reject_invalid_machine_id(bad):
    with pytest.raises(ValueError):
        Topics(bad)
