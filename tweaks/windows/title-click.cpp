// Hyprbars consumes title presses before Hyprland's keybindings. Expose
// left button transitions to Lua without handling or modifying the input.
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <linux/input-event-codes.h>

using ClickEvent = Event::CEventBus::CCustomEvent;
static SP<ClickEvent> click;
static HANDLE owner;
static CHyprSignalListener listener, reload;

APICALL EXPORT std::string PLUGIN_API_VERSION() { return HYPRLAND_API_VERSION; }

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    if (std::string(__hyprland_api_get_hash()) != __hyprland_api_get_client_hash())
        throw std::runtime_error("Rebuild title-click for the running Hyprland");
    owner = handle;
    click = makeShared<ClickEvent>("kuraeow.title_tap", std::vector{ClickEvent::TYPE_BOOL});
    if (!HyprlandAPI::addEvent(handle, click))
        throw std::runtime_error("Cannot register title click event");
    // Hyprland 0.57 recreates its Lua listeners on reload but keeps plugins.
    reload = Event::bus()->m_events.config.reloaded.listen([] {
        Event::bus()->m_events.pluginEventAdded.emit(click);
    });
    listener = Event::bus()->m_events.input.mouse.button.listen(
        [](IPointer::SButtonEvent e, Event::SCallbackInfo&) {
            if (e.button == BTN_LEFT)
                (void)click->emit({e.state == WL_POINTER_BUTTON_STATE_PRESSED});
        });
    return {"kuraeow-title-click", "Title bar click events for the dock", "kuraeow", "1.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    listener.reset();
    reload.reset();
    (void)HyprlandAPI::removeEvent(owner, "kuraeow.title_tap");
    click.reset();
}
