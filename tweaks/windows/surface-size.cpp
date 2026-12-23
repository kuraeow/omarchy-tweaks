// Lua window.size is the layout target. The client can still be displaying
// its old buffer for several frames after leaving the minimized workspace.
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/state/ViewState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/protocols/core/Compositor.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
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

static PHLWINDOW findWindow(lua_State* L) {
    std::string_view address = luaL_checkstring(L, 1);
    if (address.starts_with("0x"))
        address.remove_prefix(2);
    uintptr_t id = 0;
    if (std::from_chars(address.begin(), address.end(), id, 16).ec != std::errc{})
        return {};
    for (const auto& w : Desktop::windowState()->windows()) {
        if (w && reinterpret_cast<uintptr_t>(w.get()) == id)
            return w;
    }
    return {};
}

static int surfaceSize(lua_State* L) {
    auto w = findWindow(L);
    if (!w)
        return 0;
    auto surface = w->resource();
    if (!surface)
        return 0;
    lua_pushnumber(L, surface->m_current.size.x);
    lua_pushnumber(L, surface->m_current.size.y);
    return 2;
}

// Read the client request before floating workspace placement overwrites it.
static int popupGeometry(lua_State* L) {
    auto w = findWindow(L);
    if (!w || !w->backend().traits().overrideRedirect)
        return 0;
    const auto box = w->backend().geometry().box;
    if (box.w <= 0 || box.h <= 0)
        return 0;
    lua_pushnumber(L, box.x);
    lua_pushnumber(L, box.y);
    lua_pushnumber(L, box.w);
    lua_pushnumber(L, box.h);
    return 4;
}

APICALL EXPORT std::string PLUGIN_API_VERSION() { return HYPRLAND_API_VERSION; }
APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    if (std::string(__hyprland_api_get_hash()) != __hyprland_api_get_client_hash())
        throw std::runtime_error("Rebuild surface-size for the running Hyprland");
    if (!HyprlandAPI::addLuaFunction(handle, "kuraeow", "surface_size", surfaceSize))
        throw std::runtime_error("Cannot register surface_size");
    if (!HyprlandAPI::addLuaFunction(handle, "kuraeow", "window_at", windowAt))
        throw std::runtime_error("Cannot register window_at");
    if (!HyprlandAPI::addLuaFunction(handle, "kuraeow", "popup_geometry", popupGeometry))
        throw std::runtime_error("Cannot register popup_geometry");
    return {"kuraeow-surface-size", "Read committed surface dimensions", "kuraeow", "1.0"};
}
APICALL EXPORT void PLUGIN_EXIT() {}
