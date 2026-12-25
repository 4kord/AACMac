#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <dwrite_3.h>
#include <directmanipulation.h>
#include <stdio.h>

static int failed;

static void check(const char *what, HRESULT hr)
{
    printf("%s %s\n", what, SUCCEEDED(hr) ? "ok" : "FAIL");
    if (FAILED(hr)) { printf("  %08lx\n", hr); failed = 1; }
}

static UINT32 match(IDWriteFontSet *set, const WCHAR *family, DWRITE_FONT_WEIGHT *weight)
{
    IDWriteFontSet *fonts = NULL;
    IDWriteFontFaceReference *ref;
    IDWriteFontFace3 *face;
    HRESULT hr = IDWriteFontSet_GetMatchingFonts_(set, family, DWRITE_FONT_WEIGHT_BOLD, DWRITE_FONT_STRETCH_NORMAL,
                                                  DWRITE_FONT_STYLE_NORMAL, &fonts);
    UINT32 n;
    check("GetMatchingFonts", hr);
    if (FAILED(hr)) return 0;
    if ((n = IDWriteFontSet_GetFontCount(fonts)) && SUCCEEDED(IDWriteFontSet_GetFontFaceReference(fonts, 0, &ref)) &&
        SUCCEEDED(IDWriteFontFaceReference_CreateFontFace(ref, &face)))
        *weight = IDWriteFontFace3_GetWeight(face);
    return n;
}

static HRESULT WINAPI handler_QueryInterface(IDirectManipulationViewportEventHandler *h, REFIID iid, void **out) { *out = h; return S_OK; }
static ULONG WINAPI handler_AddRef(IDirectManipulationViewportEventHandler *h) { return 2; }
static ULONG WINAPI handler_Release(IDirectManipulationViewportEventHandler *h) { return 1; }
static IDirectManipulationViewportEventHandlerVtbl handler_vtbl = { handler_QueryInterface, handler_AddRef, handler_Release };
static IDirectManipulationViewportEventHandler handler = { &handler_vtbl };

int main(void)
{
    IDWriteFactory3 *factory;
    IDWriteFontSet *set;
    IDirectManipulationManager *manager;
    IDirectManipulationUpdateManager *update;
    IDirectManipulationViewport *viewport;
    DWRITE_FONT_WEIGHT weight = 0;
    DWORD cookie;
    HWND hwnd = CreateWindowA("static", "", WS_POPUP, 0, 0, 10, 10, NULL, NULL, NULL, NULL);
    HRESULT hr;

    setvbuf(stdout, NULL, _IONBF, 0);
    CoInitialize(NULL);
    if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, &IID_IDWriteFactory3, (IUnknown **)&factory)) ||
        FAILED(IDWriteFactory3_GetSystemFontSet(factory, &set))) { printf("no system font set\n"); return 1; }
    check("Tahoma Bold first", match(set, L"Tahoma", &weight) && weight == DWRITE_FONT_WEIGHT_BOLD ? S_OK : E_FAIL);
    check("unknown family is empty", match(set, L"No Such Font", &weight) == 0 ? S_OK : E_FAIL);

    hr = CoCreateInstance(&CLSID_DirectManipulationManager, NULL, CLSCTX_INPROC_SERVER, &IID_IDirectManipulationManager, (void **)&manager);
    if (FAILED(hr)) { check("DirectManipulationManager", hr); return 1; }
    check("GetUpdateManager", IDirectManipulationManager_GetUpdateManager(manager, &IID_IDirectManipulationUpdateManager, (void **)&update));
    check("CreateViewport", IDirectManipulationManager_CreateViewport(manager, NULL, hwnd, &IID_IDirectManipulationViewport, (void **)&viewport));
    check("Activate", IDirectManipulationManager_Activate(manager, hwnd));
    check("AddEventHandler", IDirectManipulationViewport_AddEventHandler(viewport, hwnd, &handler, &cookie));
    check("Enable", IDirectManipulationViewport_Enable(viewport));
    check("Update", IDirectManipulationUpdateManager_Update(update, NULL));
    return failed;
}
