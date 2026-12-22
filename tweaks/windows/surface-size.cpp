// Lua window.size is the layout target. The client can still be displaying
// its old buffer for several frames after leaving the minimized workspace.
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/state/ViewState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <lua.hpp>
#include <charconv>
#include <string_view>

// Ask the compositor which window is actually on top, including decorations.
static int windowAt(lua_State* L) {
    const Vector2D pos{luaL_checknumber(L, 1), luaL_checknumber(L, 2)};
    auto w = Desktop::viewState()->hitTest().windowAt(pos, Desktop::View::ALLOW_FLOATING | Desktop::View::RESERVED_EXTENTS);
    if (!w)
        return 0;
    lua_pushfstring(L, "%p", static_cast<void*>(w.get()));
    lua_pushboolean(L, pos.y < w->getWindowMainSurfaceBox().y);
    return 2;
}

static int surfaceSize(lua_State* L) {
    std::string_view address = luaL_checkstring(L, 1);
    if (address.starts_with("0x"))
        address.remove_prefix(2);
    uintptr_t id = 0;
    if (std::from_chars(address.begin(), address.end(), id, 16).ec != std::errc{})
        return 0;
    for (const auto& w : Desktop::windowState()->windows()) {
        if (!w || reinterpret_cast<uintptr_t>(w.get()) != id)
            continue;
        auto surface = w->resource();
        if (!surface)
            return 0;
        lua_pushnumber(L, surface->m_current.size.x);
        lua_pushnumber(L, surface->m_current.size.y);
        return 2;
    }
    return 0;
}

APICALL EXPORT std::string PLUGIN_API_VERSION() { return HYPRLAND_API_VERSION; }
APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    if (std::string(__hyprland_api_get_hash()) != __hyprland_api_get_client_hash())
        throw std::runtime_error("Rebuild surface-size for the running Hyprland");
    if (!HyprlandAPI::addLuaFunction(handle, "kuraeow", "surface_size", surfaceSize))
        throw std::runtime_error("Cannot register surface_size");
    if (!HyprlandAPI::addLuaFunction(handle, "kuraeow", "window_at", windowAt))
        throw std::runtime_error("Cannot register window_at");
    return {"kuraeow-surface-size", "Read committed surface dimensions", "kuraeow", "1.0"};
}
APICALL EXPORT void PLUGIN_EXIT() {}
