"""Claude's music tool, in the "Device control" tool set.

None of the house's speakers can search, so Home Assistant's own media tools can pause, skip and
change the volume, but cannot find anything to play. This tool lets Claude play music the same way
"play Ordinary in the living room" does: it runs HearthsidePlayMusic, which searches Spotify with the
Spotify integration's sign-in and plays the result on the room's speakers.

Claude reaches only what is exposed to Assist, so the tool is offered only while every speaker in the
settings is exposed to the assistant asking.
"""
from __future__ import annotations

import probatio

from homeassistant.components.homeassistant import async_should_expose
from homeassistant.components.llm import LLMTools
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers import intent
from homeassistant.helpers.llm import (
    LLM_API_ASSIST,
    IntentResponseDict,
    LLMContext,
    Tool,
    ToolAnnotations,
    ToolInput,
    ToolResult,
)

from .intents import DOMAIN, PlayMusic

PROMPT = (
    "The house's speakers cannot search for music. To play something, call "
    f"{DOMAIN}__play_music. For a mood or genre, ask for a playlist (\"relaxing jazz playlist\"). "
    "Pause, skip and volume use the media player tools."
)


class PlayMusicTool(Tool):
    """Searches Spotify and plays what it finds on a room's speakers."""

    name = f"{DOMAIN}__play_music"
    title = "Play music"
    integration = DOMAIN
    # It starts music on the user's own speakers and asks Spotify, which is outside the house.
    annotations = ToolAnnotations(destructive=False, open_world=True)

    def __init__(self, rooms: list[str]) -> None:
        self.description = (
            "Search Spotify and play the best match on a room's Sonos speakers. `query` is what to "
            "play: a song (\"Ordinary by Alex Warren\"), an artist (\"songs by Drake\"), an album "
            "(\"the album Abbey Road\") or a playlist (\"relaxing jazz playlist\"); \"music\" resumes "
            f"what was playing. `room` is one of: {', '.join(rooms)}, or \"everywhere\"; leave it "
            "out for the room the request came from."
        )
        self.parameters = probatio.Schema({
            probatio.Required("query"): str,
            probatio.Optional("room"): str,
        })

    async def async_call(
        self, hass: HomeAssistant, tool_input: ToolInput, llm_context: LLMContext
    ) -> ToolResult:
        slots = {
            key: {"value": value, "text": value}
            for key, value in tool_input.tool_args.items()
            if key in ("query", "room") and isinstance(value, str) and value.strip()
        }
        response = await intent.async_handle(
            hass,
            platform=llm_context.platform,
            intent_type=PlayMusic.intent_type,
            slots=slots,
            text_input=None,
            context=llm_context.context,
            language=llm_context.language,
            assistant=llm_context.assistant,
            device_id=llm_context.device_id,
        )
        return ToolResult(data=IntentResponseDict(response))


@callback
def async_get_tools(hass: HomeAssistant, llm_context: LLMContext, api_id: str) -> LLMTools | None:
    """The music tool, for the "Device control" tool set only, while its speakers are exposed."""
    if api_id != LLM_API_ASSIST or not llm_context.assistant:
        return None
    voice = hass.data.get(DOMAIN)
    settings = getattr(voice, "settings", None)
    if settings is None or not settings.speakers:
        return None
    players = [p for players in settings.speakers.values() for p in players]
    if not all(async_should_expose(hass, llm_context.assistant, p) for p in players):
        return None
    rooms = [settings.room_name(r) for r in settings.rooms_with_speakers()]
    return LLMTools(tools=[PlayMusicTool(rooms)], prompt=PROMPT)
