// Node-API build of hldx's dx12.cpp, compiled unmodified against the hl.h shim.
//
// On top of the original primitives:
// - the swapchain is emulated with textures, not displayed
//   (resize, get_back_buffer, get_current_back_buffer_index, command_queue_present)
// - js_* : textures shared with the page, where the scenes are displayed
// - mem_* : raw memory access, used by hlemu.Bytes / structs on the JS side

#include "dx12.cpp"
#include <dxgi1_6.h>

#include <delayimp.h>
#include <deque>

hl_type hlt_bytes, hlt_i32, hlt_bool, hlt_dyn, hlt_abstract;

// Electron exports Node-API from its own executable: redirect "node.exe" imports there
static FARPROC WINAPI loadExeHook( unsigned int event, DelayLoadInfo *info ) {
	if( event != dliNotePreLoadLibrary || _stricmp(info->szDll, "node.exe") != 0 ) return nullptr;
	return (FARPROC)GetModuleHandle(nullptr);
}
decltype(__pfnDliNotifyHook2) __pfnDliNotifyHook2 = loadExeHook;

// hide-dx12.log in the session logs (HIDE_SESSION_LOGS, set by the main process), in %TEMP% without it.
// Opened in append mode, the line starts with the time.
static FILE *js_log_open() {
	char file[MAX_PATH];
	DWORD n = GetEnvironmentVariableA("HIDE_SESSION_LOGS", file, MAX_PATH);
	if( n > 0 && n < MAX_PATH - 32 )
		strcat_s(file, "\\");
	else {
		n = GetTempPathA(MAX_PATH, file);
		if( n == 0 || n >= MAX_PATH - 32 ) return NULL;
	}
	FILE *f = NULL;
	if( strcat_s(file, "hide-dx12.log") != 0 || fopen_s(&f, file, "a") != 0 ) return NULL;
	SYSTEMTIME t;
	GetLocalTime(&t);
	fprintf(f, "%04d-%02d-%02d %02d:%02d:%02d.%03d ", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
	return f;
}

// ---- device removal : its reason and the DRED data (last GPU operations, page fault) are logged

// before the device creation : the settings apply to the devices created after
static void js_enable_dred() {
	ID3D12DeviceRemovedExtendedDataSettings *s = NULL;
	if( FAILED(D3D12GetDebugInterface(IID_PPV_ARGS(&s))) ) return;
	s->SetAutoBreadcrumbsEnablement(D3D12_DRED_ENABLEMENT_FORCED_ON);
	s->SetPageFaultEnablement(D3D12_DRED_ENABLEMENT_FORCED_ON);
	s->Release();
}

static const char *js_removed_reason_name( HRESULT r ) {
	switch( r ) {
	case DXGI_ERROR_DEVICE_HUNG: return "DEVICE_HUNG";
	case DXGI_ERROR_DEVICE_REMOVED: return "DEVICE_REMOVED";
	case DXGI_ERROR_DEVICE_RESET: return "DEVICE_RESET";
	case DXGI_ERROR_DRIVER_INTERNAL_ERROR: return "DRIVER_INTERNAL_ERROR";
	case DXGI_ERROR_INVALID_CALL: return "INVALID_CALL";
	default: return "?";
	}
}

static void js_log_breadcrumbs( FILE *f, ID3D12DeviceRemovedExtendedData *dred ) {
	static const char *ops[] = {
		"SetMarker", "BeginEvent", "EndEvent", "DrawInstanced", "DrawIndexedInstanced", "ExecuteIndirect", "Dispatch",
		"CopyBufferRegion", "CopyTextureRegion", "CopyResource", "CopyTiles", "ResolveSubresource", "ClearRenderTargetView",
		"ClearUnorderedAccessView", "ClearDepthStencilView", "ResourceBarrier", "ExecuteBundle", "Present", "ResolveQueryData",
		"BeginSubmission", "EndSubmission",
	};
	D3D12_DRED_AUTO_BREADCRUMBS_OUTPUT out = {};
	if( FAILED(dred->GetAutoBreadcrumbsOutput(&out)) ) {
		fprintf(f, "  no breadcrumbs\n");
		return;
	}
	for( auto n = out.pHeadAutoBreadcrumbNode; n; n = n->pNext ) {
		UINT done = n->pLastBreadcrumbValue ? *n->pLastBreadcrumbValue : 0;
		fprintf(f, "  list %ls on queue %ls : %u / %u operations completed\n", n->pCommandListDebugNameW ? n->pCommandListDebugNameW : L"?",
			n->pCommandQueueDebugNameW ? n->pCommandQueueDebugNameW : L"?", done, n->BreadcrumbCount);
		if( done >= n->BreadcrumbCount ) continue;
		// the operations around the first one not completed
		UINT start = done > 16 ? done - 16 : 0;
		UINT end = done + 16 < n->BreadcrumbCount ? done + 16 : n->BreadcrumbCount;
		for( UINT i = start; i < end; i++ ) {
			int op = n->pCommandHistory[i];
			if( op >= 0 && op < (int)(sizeof(ops) / sizeof(ops[0])) )
				fprintf(f, "    %u %s%s\n", i, ops[op], i == done ? " <- not completed" : "");
			else
				fprintf(f, "    %u op %d%s\n", i, op, i == done ? " <- not completed" : "");
		}
	}
}

static void js_log_page_fault( FILE *f, ID3D12DeviceRemovedExtendedData *dred ) {
	D3D12_DRED_PAGE_FAULT_OUTPUT out = {};
	if( FAILED(dred->GetPageFaultAllocationOutput(&out)) || out.PageFaultVA == 0 ) {
		fprintf(f, "  no page fault\n");
		return;
	}
	fprintf(f, "  page fault at 0x%llx\n", (unsigned long long)out.PageFaultVA);
	for( auto n = out.pHeadExistingAllocationNode; n; n = n->pNext )
		fprintf(f, "    existing %ls (type %d)\n", n->ObjectNameW ? n->ObjectNameW : L"?", (int)n->AllocationType);
	for( auto n = out.pHeadRecentFreedAllocationNode; n; n = n->pNext )
		fprintf(f, "    recently freed %ls (type %d)\n", n->ObjectNameW ? n->ObjectNameW : L"?", (int)n->AllocationType);
}

// once per device, the first time it is found removed
static void js_log_removed() {
	static ID3D12Device *logged = NULL;
	ID3D12Device *dev = static_driver ? static_driver->device : NULL;
	if( dev == NULL || dev == logged ) return;
	HRESULT reason = dev->GetDeviceRemovedReason();
	if( reason == S_OK ) return;
	logged = dev;
	FILE *f = js_log_open();
	if( !f ) return;
	fprintf(f, "device removed : 0x%08X %s\n", (unsigned)reason, js_removed_reason_name(reason));
	ID3D12DeviceRemovedExtendedData *dred = NULL;
	if( SUCCEEDED(dev->QueryInterface(IID_PPV_ARGS(&dred))) ) {
		js_log_breadcrumbs(f, dred);
		js_log_page_fault(f, dred);
		dred->Release();
	} else
		fprintf(f, "  no DRED data\n");
	fprintf(f, "\n");
	fclose(f);
}

// the pages of the renderer process share the addon : they use the same device

static void js_release_presents( ID3D12Device *lost );

static dx_driver *js_create( HWND window, DriverInitFlag flags, uchar *dev_desc ) {
	if( static_driver && static_driver->device ) {
		if( static_driver->device->GetDeviceRemovedReason() == S_OK )
			return static_driver;
		js_log_removed();
		js_release_presents(static_driver->device);
	}
	js_enable_dred();
	dx_driver *drv = HL_NAME(create)(window, flags, dev_desc);
	// D3D12CreateDevice returns the existing device of the adapter while it is referenced, even removed
	if( drv && drv->device->GetDeviceRemovedReason() != S_OK ) {
		FILE *f = js_log_open();
		if( f ) {
			fprintf(f, "device recreated : still removed, the removed device is still referenced\n\n");
			fclose(f);
		}
	}
	return drv;
}

static hl_shim::Register js_reg_create("create", hl_shim::wrap<&js_create>());

// "ok", "no device" or "removed 0x<reason> <name>" (then logged with its DRED data)
static napi_value js_device_state( napi_env env, napi_callback_info info ) {
	char text[64] = "no device";
	if( static_driver && static_driver->device ) {
		HRESULT reason = static_driver->device->GetDeviceRemovedReason();
		if( reason == S_OK )
			strcpy_s(text, "ok");
		else {
			js_log_removed();
			sprintf_s(text, "removed 0x%08X %s", (unsigned)reason, js_removed_reason_name(reason));
		}
	}
	napi_value v;
	napi_create_string_utf8(env, text, NAPI_AUTO_LENGTH, &v);
	return v;
}

static hl_shim::Register js_reg_device_state("js_device_state", &js_device_state);

// ---- swapchain emulation : one per command queue (driver), selected by resize / present

#define JS_MAX_BUFFERS 8

struct js_swapchain {
	ID3D12Device *device; // a queue address can be reused
	int count;
	int index;
	ID3D12Resource *buffers[JS_MAX_BUFFERS];
	ID3D12Fence *fence;
	UINT64 fenceValue;
};

static std::map<ID3D12CommandQueue*, js_swapchain> js_swaps;
static js_swapchain *js_cur = NULL;

static void js_release_buffers( js_swapchain *sc ) {
	for( int i = 0; i < sc->count; i++ ) {
		if( sc->buffers[i] ) sc->buffers[i]->Release();
		sc->buffers[i] = NULL;
	}
	sc->count = 0;
}

// a render target in the COMMON layout (== PRESENT) ; with shared, an NT handle for Chromium
static ID3D12Resource *js_create_target( int width, int height, DXGI_FORMAT format, HANDLE *shared ) {
	D3D12_HEAP_PROPERTIES heap = {};
	heap.Type = D3D12_HEAP_TYPE_DEFAULT;
	D3D12_RESOURCE_DESC desc = {};
	desc.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
	desc.Width = width;
	desc.Height = height;
	desc.DepthOrArraySize = 1;
	desc.MipLevels = 1;
	desc.Format = format;
	desc.SampleDesc.Count = 1;
	desc.Flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET;
	// simultaneous access: the texture stays in the COMMON layout, readable by Chromium's
	// D3D11 device without a cross-API barrier
	if( shared ) desc.Flags |= D3D12_RESOURCE_FLAG_ALLOW_SIMULTANEOUS_ACCESS;
	ID3D12Resource *res = NULL;
	CHKERR(static_driver->device->CreateCommittedResource(&heap, shared ? D3D12_HEAP_FLAG_SHARED : D3D12_HEAP_FLAG_NONE, &desc, D3D12_RESOURCE_STATE_COMMON, NULL, IID_PPV_ARGS(&res)));
	if( shared ) CHKERR(static_driver->device->CreateSharedHandle(res, NULL, GENERIC_ALL, NULL, shared));
	return res;
}

static js_swapchain *js_select( ID3D12CommandQueue *q ) {
	js_swapchain *sc = &js_swaps[q];
	if( sc->device != static_driver->device ) {
		js_release_buffers(sc);
		if( sc->fence ) sc->fence->Release();
		*sc = {};
		sc->device = static_driver->device;
		CHKERR(sc->device->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&sc->fence)));
	}
	js_cur = sc;
	return sc;
}

static js_swapchain *js_current() {
	if( js_cur == NULL ) hl_error("no swapchain");
	return js_cur;
}

static void js_resize( ID3D12CommandQueue *directQueue, int width, int height, int buffer_count, DXGI_FORMAT format ) {
	js_swapchain *sc = js_select(directQueue);
	if( buffer_count > JS_MAX_BUFFERS ) hl_error("too many back buffers");
	js_release_buffers(sc);
	for( int i = 0; i < buffer_count; i++ ) {
		sc->buffers[i] = js_create_target(width, height, format, NULL);
		sc->buffers[i]->SetName(L"JS_BACKBUFFER");
	}
	sc->count = buffer_count;
	sc->index = 0;
}

// like IDXGISwapChain::GetBuffer, the caller owns a reference
static ID3D12Resource *js_get_back_buffer( int index ) {
	js_swapchain *sc = js_current();
	if( index < 0 || index >= sc->count ) return NULL;
	sc->buffers[index]->AddRef();
	return sc->buffers[index];
}

static int js_get_current_back_buffer_index() {
	return js_current()->index;
}

// does not wait for the GPU : see js_on_present_done / js_present_wait
static void js_command_queue_present( ID3D12CommandQueue *q, bool vsync ) {
	js_swapchain *sc = js_select(q);
	CHKERR(q->Signal(sc->fence, ++sc->fenceValue));
	js_log_removed();
	if( sc->count == 0 ) return;
	sc->index = (sc->index + 1) % sc->count;
}

static hl_shim::Register js_reg_resize("resize", hl_shim::wrap<&js_resize>());
static hl_shim::Register js_reg_get_back_buffer("get_back_buffer", hl_shim::wrap<&js_get_back_buffer>());
static hl_shim::Register js_reg_get_current_back_buffer_index("get_current_back_buffer_index", hl_shim::wrap<&js_get_current_back_buffer_index>());
static hl_shim::Register js_reg_command_queue_present("command_queue_present", hl_shim::wrap<&js_command_queue_present>());

// ---- end of the presents : no fence is shared with Chromium, the page must not read the shared
// textures before the GPU has written them

struct js_present_callback {
	ID3D12Fence *fence; // NULL : nothing to wait for
	UINT64 value;
	napi_ref callback;
};

struct js_present_queue {
	napi_threadsafe_function notify;
	HANDLE event;
	HANDLE wait;
	std::deque<js_present_callback> pending;
};

static std::map<napi_env, js_present_queue> js_presents;

// on a thread of the Windows pool
static void CALLBACK js_present_reached( void *notify, BOOLEAN ) {
	napi_call_threadsafe_function((napi_threadsafe_function)notify, NULL, napi_tsfn_nonblocking);
}

// on the page thread : in the order of the presents, several can be reached by a single event
static void js_present_dispatch( napi_env env, napi_value, void*, void* ) {
	auto it = env ? js_presents.find(env) : js_presents.end();
	if( it == js_presents.end() ) return;
	js_present_queue &p = it->second;
	while( !p.pending.empty() ) {
		js_present_callback c = p.pending.front();
		if( c.fence && c.fence->GetCompletedValue() < c.value ) return;
		p.pending.pop_front();
		if( c.fence ) c.fence->Release();

		napi_value callback, global;
		napi_get_reference_value(env, c.callback, &callback);
		napi_delete_reference(env, c.callback);
		napi_get_global(env, &global);
		if( napi_call_function(env, global, callback, 0, NULL, NULL) != napi_ok ) {
			// the exception is reported when returning, the next callbacks are called after
			SetEvent(p.event);
			return;
		}
	}
}

static void js_present_init( napi_env env ) {
	js_present_queue &p = js_presents[env];
	napi_value name;
	napi_create_string_utf8(env, "js_present", NAPI_AUTO_LENGTH, &name);
	napi_create_threadsafe_function(env, NULL, NULL, name, 0, 1, NULL, NULL, NULL, js_present_dispatch, &p.notify);
	napi_unref_threadsafe_function(env, p.notify);
	p.event = CreateEvent(NULL, FALSE, FALSE, NULL);
	RegisterWaitForSingleObject(&p.wait, p.event, js_present_reached, p.notify, INFINITE, WT_EXECUTEINWAITTHREAD);
}

static void js_present_release( napi_env env ) {
	auto it = js_presents.find(env);
	if( it == js_presents.end() ) return;
	// returns once no callback is running
	UnregisterWaitEx(it->second.wait, INVALID_HANDLE_VALUE);
	CloseHandle(it->second.event);
	for( auto &c : it->second.pending )
		if( c.fence ) c.fence->Release();
	js_presents.erase(it);
}

// device lost : its fences and swapchains would keep it alive, the callbacks waiting for it are called
static void js_release_presents( ID3D12Device *lost ) {
	for( auto &it : js_presents ) {
		for( auto &c : it.second.pending ) {
			if( c.fence == NULL ) continue;
			ID3D12Device *dev = NULL;
			c.fence->GetDevice(IID_PPV_ARGS(&dev));
			if( dev ) dev->Release();
			if( dev != lost ) continue;
			c.fence->Release();
			c.fence = NULL;
		}
		SetEvent(it.second.event);
	}

	for( auto it = js_swaps.begin(); it != js_swaps.end(); ) {
		auto next = std::next(it);
		if( it->second.device == lost ) {
			js_release_buffers(&it->second);
			if( it->second.fence ) it->second.fence->Release();
			if( js_cur == &it->second ) js_cur = NULL;
			js_swaps.erase(it);
		}
		it = next;
	}
}

// js_on_present_done(queue, callback) : called asynchronously once the GPU has completed the presents of the queue
static napi_value js_on_present_done( napi_env env, napi_callback_info info ) {
	size_t argc = 2;
	napi_value argv[2];
	napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
	js_present_queue &p = js_presents[env];
	js_present_callback c = {};
	napi_create_reference(env, argv[1], 1, &c.callback);

	auto sc = js_swaps.find(hl_shim::fromJs<ID3D12CommandQueue*>(env, argv[0]));
	if( sc != js_swaps.end() && sc->second.fence ) {
		c.fence = sc->second.fence;
		c.value = sc->second.fenceValue;
		c.fence->AddRef();
	}
	p.pending.push_back(c);

	// fails when the device is removed : its fences are then completed
	if( c.fence == NULL || FAILED(c.fence->SetEventOnCompletion(c.value, p.event)) )
		SetEvent(p.event);
	return nullptr;
}

// blocks until the GPU has completed the presents of the queue
static void js_present_wait( ID3D12CommandQueue *q ) {
	auto sc = js_swaps.find(q);
	if( sc == js_swaps.end() || sc->second.fence == NULL ) return;
	// without event, returns once the value is reached
	sc->second.fence->SetEventOnCompletion(sc->second.fenceValue, NULL);
	js_log_removed();
}

static hl_shim::Register js_reg_on_present_done("js_on_present_done", &js_on_present_done);
static hl_shim::Register js_reg_present_wait("js_present_wait", hl_shim::wrap<&js_present_wait>());

// ---- textures shared with the page : each scene copies its output into them, the page draws
// them into the canvas of the scene with WebGPU (see dx.Display).
// Owned by the page (env) creating them : released with it on reload (js_release_page).

struct js_shared_texture {
	HANDLE handle;
	napi_env env;
};

static std::map<ID3D12Resource*, js_shared_texture> js_shared;

static napi_value js_shared_texture_create( napi_env env, napi_callback_info info ) {
	size_t argc = 2;
	napi_value argv[2];
	napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
	try {
		HANDLE handle = NULL;
		ID3D12Resource *res = js_create_target(hl_shim::arg<int>(env, argv, 0), hl_shim::arg<int>(env, argv, 1), DXGI_FORMAT_R8G8B8A8_UNORM, &handle);
		res->SetName(L"JS_SHARED");
		js_shared[res] = { handle, env };
		return hl_shim::toJs(env, res);
	} catch( hl_shim_error &e ) {
		napi_throw_error(env, nullptr, e.msg);
		return nullptr;
	}
}

static HANDLE js_shared_texture_handle( ID3D12Resource *res ) {
	auto it = js_shared.find(res);
	return it == js_shared.end() ? NULL : it->second.handle;
}

static void js_shared_texture_free( std::map<ID3D12Resource*, js_shared_texture>::iterator it ) {
	CloseHandle(it->second.handle);
	it->first->Release();
	js_shared.erase(it);
}

static void js_shared_texture_release( ID3D12Resource *res ) {
	auto it = js_shared.find(res);
	if( it != js_shared.end() ) js_shared_texture_free(it);
}

// The high performance GPU (as Chromium takes it with force_high_performance_gpu) : its index in
// list_devices (the hardware adapters in the order of DXGI), -1 when it is unknown. The page passes
// its name to the driver, so that the addon and Chromium share their textures on the same GPU.
static int js_high_performance_device() {
	IDXGIFactory6 *factory = NULL;
	if( FAILED(CreateDXGIFactory2(0, IID_PPV_ARGS(&factory))) ) return -1;
	IDXGIAdapter1 *adapter = NULL;
	int found = -1;
	if( SUCCEEDED(factory->EnumAdapterByGpuPreference(0, DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE, IID_PPV_ARGS(&adapter))) ) {
		DXGI_ADAPTER_DESC1 best;
		adapter->GetDesc1(&best);
		adapter->Release();
		UINT index = 0;
		int write = 0;
		while( found < 0 && factory->EnumAdapters1(index++, &adapter) != DXGI_ERROR_NOT_FOUND ) {
			DXGI_ADAPTER_DESC1 desc;
			adapter->GetDesc1(&desc);
			if( (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) == 0 ) {
				if( desc.AdapterLuid.LowPart == best.AdapterLuid.LowPart && desc.AdapterLuid.HighPart == best.AdapterLuid.HighPart ) found = write;
				write++;
			}
			adapter->Release();
		}
	}
	factory->Release();
	return found;
}

static hl_shim::Register js_reg_high_performance_device("js_high_performance_device", hl_shim::wrap<&js_high_performance_device>());
static hl_shim::Register js_reg_shared_texture_create("js_shared_texture_create", &js_shared_texture_create);
static hl_shim::Register js_reg_shared_texture_handle("js_shared_texture_handle", hl_shim::wrap<&js_shared_texture_handle>());
static hl_shim::Register js_reg_shared_texture_release("js_shared_texture_release", hl_shim::wrap<&js_shared_texture_release>());

// ---- raw memory

static void *mem_alloc( int size ) { return calloc(1, size > 0 ? size : 1); }
static void mem_free( void *p ) { free(p); }
static void mem_copy( vbyte *dst, vbyte *src, int size ) { memmove(dst, src, size); }
static void mem_fill( vbyte *dst, int value, int size ) { memset(dst, value, size); }
static int mem_get_ui8( vbyte *p ) { return *p; }
static void mem_set_ui8( vbyte *p, int v ) { *p = (vbyte)v; }
static int mem_get_ui16( vbyte *p ) { return *(unsigned short*)p; }
static void mem_set_ui16( vbyte *p, int v ) { *(unsigned short*)p = (unsigned short)v; }
static int mem_get_i32( vbyte *p ) { return *(int*)p; }
static void mem_set_i32( vbyte *p, int v ) { *(int*)p = v; }
static double mem_get_f32( vbyte *p ) { return *(float*)p; }
static void mem_set_f32( vbyte *p, double v ) { *(float*)p = (float)v; }
static double mem_get_f64( vbyte *p ) { return *(double*)p; }
static void mem_set_f64( vbyte *p, double v ) { *(double*)p = v; }
// pointers stored in memory (JS numbers, null when 0) : the 64 bits integers are read as two i32
static vbyte *mem_get_ptr( vbyte *p ) { return *(vbyte**)p; }
static void mem_set_ptr( vbyte *p, vbyte *v ) { *(vbyte**)p = v; }
static int mem_ustrlen( uchar *p ) { return ustrlen(p); }

#define MEM_PRIM(name) static hl_shim::Register mem_reg_##name(#name, hl_shim::wrap<&name>());
MEM_PRIM(mem_alloc)
MEM_PRIM(mem_free)
MEM_PRIM(mem_copy)
MEM_PRIM(mem_fill)
MEM_PRIM(mem_get_ui8)
MEM_PRIM(mem_set_ui8)
MEM_PRIM(mem_get_ui16)
MEM_PRIM(mem_set_ui16)
MEM_PRIM(mem_get_i32)
MEM_PRIM(mem_set_i32)
MEM_PRIM(mem_get_f32)
MEM_PRIM(mem_set_f32)
MEM_PRIM(mem_get_f64)
MEM_PRIM(mem_set_f64)
MEM_PRIM(mem_get_ptr)
MEM_PRIM(mem_set_ptr)
MEM_PRIM(mem_ustrlen)

// mem_address(ArrayBuffer | TypedArray | DataView) : native address of the data.
// V8 never moves an ArrayBuffer backing store, the address stays valid while the
// buffer is alive.
static napi_value mem_address( napi_env env, napi_callback_info info ) {
	size_t argc = 1;
	napi_value argv[1];
	napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
	void *data = NULL;
	bool is;
	if( napi_is_arraybuffer(env, argv[0], &is) == napi_ok && is ) {
		size_t len;
		napi_get_arraybuffer_info(env, argv[0], &data, &len);
	} else if( napi_is_typedarray(env, argv[0], &is) == napi_ok && is ) {
		napi_typedarray_type type;
		size_t len, offset;
		napi_value ab;
		napi_get_typedarray_info(env, argv[0], &type, &len, &data, &ab, &offset);
	} else if( napi_is_dataview(env, argv[0], &is) == napi_ok && is ) {
		size_t len, offset;
		napi_value ab;
		napi_get_dataview_info(env, argv[0], &len, &data, &ab, &offset);
	} else {
		napi_throw_type_error(env, nullptr, "mem_address : ArrayBuffer, TypedArray or DataView expected");
		return nullptr;
	}
	return hl_shim::toJs<void*>(env, data);
}
static hl_shim::Register mem_reg_address("mem_address", &mem_address);

// ---- descriptor copies checked against the live heaps
//
// A copy from a released heap (or past the end of one) crashes in the GPU driver and takes the
// tool down. The live heaps are kept with their CPU range : a bad copy throws a JS exception
// instead, and is logged with its JS stack in hide-dx12.log (js_log_open).

struct js_heap_range { uintptr_t start; size_t bytes; };
static std::map<ID3D12DescriptorHeap*, js_heap_range> js_heaps;
static std::map<uintptr_t, size_t> js_heap_starts;

static ID3D12DescriptorHeap *js_descriptor_heap_create( D3D12_DESCRIPTOR_HEAP_DESC *desc ) {
	ID3D12DescriptorHeap *heap = HL_NAME(descriptor_heap_create)(desc);
	if( heap ) {
		uintptr_t start = heap->GetCPUDescriptorHandleForHeapStart().ptr;
		size_t bytes = (size_t)desc->NumDescriptors * static_driver->device->GetDescriptorHandleIncrementSize(desc->Type);
		js_heaps[heap] = { start, bytes };
		js_heap_starts[start] = bytes;
	}
	return heap;
}

// a JS error, logged with its stack in hide-dx12.log
static napi_value js_log( napi_env env, const char *msg ) {
	napi_value text, err, stack;
	napi_create_string_utf8(env, msg, NAPI_AUTO_LENGTH, &text);
	napi_create_error(env, nullptr, text, &err);
	char trace[12288] = "";
	size_t len;
	if( napi_get_named_property(env, err, "stack", &stack) == napi_ok )
		napi_get_value_string_utf8(env, stack, trace, sizeof(trace), &len);
	FILE *f = js_log_open();
	if( f ) {
		fprintf(f, "%s\n\n", trace);
		fclose(f);
	}
	return err;
}

// ---- COM objects owned by a page : what it has not released is released with it (js_release_page)

struct js_owned { napi_env env; int refs; };
static std::map<IUnknown*, js_owned> js_objects;

static void js_own( napi_env env, IUnknown *obj ) {
	// get_device / get_factory / get_adapter : shared by the pages, not owned
	if( obj == static_driver->device || obj == static_driver->factory || obj == static_driver->adapter ) return;
	auto &o = js_objects[obj];
	o.env = env;
	o.refs++;
}

static napi_value js_resource_release( napi_env env, napi_callback_info info ) {
	size_t argc = 1;
	napi_value argv[1];
	napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
	IUnknown *res = hl_shim::fromJs<IUnknown*>(env, argv[0]);
	if( res == NULL ) return nullptr;
	auto own = js_objects.find(res);
	if( own != js_objects.end() && --own->second.refs == 0 )
		js_objects.erase(own);
	auto it = js_heaps.find((ID3D12DescriptorHeap*)res);
	if( res->Release() == 0 && it != js_heaps.end() ) {
		if( getenv("GS_DX12_TRACE") ) {
			char msg[160];
			snprintf(msg, sizeof(msg), "heap released 0x%llx (%zu bytes)", (unsigned long long)it->second.start, it->second.bytes);
			js_log(env, msg);
		}
		js_heap_starts.erase(it->second.start);
		js_heaps.erase(it);
	}
	return nullptr;
}

// the page's queues are idle once their fence is reached ; their emulated swapchains are released.
// The fence is created on the queue's device : after a device loss, it can differ from static_driver's
// (a fence of another device is never signaled), and a removed device creates none (nothing to wait for).
static void js_wait_page_queues( napi_env env ) {
	HANDLE ev = CreateEvent(NULL, FALSE, FALSE, NULL);

	for( auto &o : js_objects ) {
		ID3D12CommandQueue *q = NULL;
		if( o.second.env != env || FAILED(o.first->QueryInterface(IID_PPV_ARGS(&q))) ) continue;

		ID3D12Device *dev = NULL;
		ID3D12Fence *fence = NULL;
		if( SUCCEEDED(q->GetDevice(IID_PPV_ARGS(&dev))) && SUCCEEDED(dev->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&fence)))
			&& SUCCEEDED(q->Signal(fence, 1)) && SUCCEEDED(fence->SetEventOnCompletion(1, ev)) )
			WaitForSingleObject(ev, INFINITE);
		if( fence ) fence->Release();
		if( dev ) dev->Release();

		auto sc = js_swaps.find(q);
		if( sc != js_swaps.end() ) {
			js_release_buffers(&sc->second);
			if( sc->second.fence ) sc->second.fence->Release();
			if( js_cur == &sc->second ) js_cur = NULL;
			js_swaps.erase(sc);
		}
		q->Release();
	}

	CloseHandle(ev);
}

// env cleanup hook : the copies recorded since the last present are never submitted
static void js_release_page( void *env ) {
	js_present_release((napi_env)env);
	if( static_driver && static_driver->device ) js_wait_page_queues((napi_env)env);

	for( auto it = js_shared.begin(); it != js_shared.end(); ) {
		auto next = std::next(it);
		if( it->second.env == (napi_env)env ) js_shared_texture_free(it);
		it = next;
	}

	for( auto it = js_objects.begin(); it != js_objects.end(); ) {
		auto next = std::next(it);
		if( it->second.env == (napi_env)env ) {
			auto heap = js_heaps.find((ID3D12DescriptorHeap*)it->first);
			if( heap != js_heaps.end() ) {
				js_heap_starts.erase(heap->second.start);
				js_heaps.erase(heap);
			}
			for( int i = 0; i < it->second.refs; i++ )
				it->first->Release();
			js_objects.erase(it);
		}
		it = next;
	}
}

static bool js_heap_contains( uintptr_t p, size_t bytes ) {
	auto it = js_heap_starts.upper_bound(p);
	if( it == js_heap_starts.begin() ) return false;
	--it;
	return p + bytes <= it->first + it->second;
}

static napi_value js_copy_descriptors_simple( napi_env env, napi_callback_info info ) {
	// count, dst (low, high), src (low, high), type
	size_t argc = 6;
	napi_value argv[6];
	napi_get_cb_info(env, info, &argc, argv, nullptr, nullptr);
	int count = hl_shim::arg<int>(env, argv, 0);
	D3D12_CPU_DESCRIPTOR_HANDLE dst = hl_shim::arg<D3D12_CPU_DESCRIPTOR_HANDLE>(env, argv, 1);
	D3D12_CPU_DESCRIPTOR_HANDLE src = hl_shim::arg<D3D12_CPU_DESCRIPTOR_HANDLE>(env, argv, 3);
	D3D12_DESCRIPTOR_HEAP_TYPE type = hl_shim::arg<D3D12_DESCRIPTOR_HEAP_TYPE>(env, argv, 5);
	size_t bytes = (size_t)count * static_driver->device->GetDescriptorHandleIncrementSize(type);
	const char *bad = !js_heap_contains(src.ptr, bytes) ? "source" : !js_heap_contains(dst.ptr, bytes) ? "destination" : NULL;
	if( bad == NULL ) {
		static_driver->device->CopyDescriptorsSimple(count, dst, src, type);
		return nullptr;
	}
	char msg[2048];
	int pos = snprintf(msg, sizeof(msg), "copyDescriptorsSimple : the %s is not in a live descriptor heap (%d descriptors of type %d, src 0x%llx, dst 0x%llx)", bad, count, (int)type, (unsigned long long)src.ptr, (unsigned long long)dst.ptr);
	if( getenv("GS_DX12_TRACE") )
		for( auto &h : js_heap_starts )
			if( pos < (int)sizeof(msg) - 64 ) pos += snprintf(msg + pos, sizeof(msg) - pos, "\n  live 0x%llx +%zu", (unsigned long long)h.first, h.second);
	napi_throw(env, js_log(env, msg));
	return nullptr;
}

static hl_shim::Register js_reg_descriptor_heap_create("descriptor_heap_create", hl_shim::wrap<&js_descriptor_heap_create>());
static hl_shim::Register js_reg_resource_release("resource_release", &js_resource_release);
static hl_shim::Register js_reg_copy_descriptors_simple("copy_descriptors_simple", &js_copy_descriptors_simple);

// dxcompiler.dll loads dxil.dll (shader signing) by name, from the executable directory:
// preload it from the addon directory, otherwise unsigned shaders make PSO creation fail
static void js_preload_dxil() {
	HMODULE self = NULL;
	GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)&js_preload_dxil, &self);
	wchar_t path[MAX_PATH];
	DWORD len = GetModuleFileNameW(self, path, MAX_PATH);
	while( len > 0 && path[len - 1] != L'\\' && path[len - 1] != L'/' ) len--;
	path[len] = 0;
	wcscat_s(path, L"dxil.dll");
	LoadLibraryW(path);
}

// Windows runs the page thread on the efficiency cores when the window is not in the foreground
// (FBX conversions, shader compilations... more than 1.5x slower) : full speed on the thread loading the addon
static void js_high_qos() {
	THREAD_POWER_THROTTLING_STATE s = {};
	s.Version = THREAD_POWER_THROTTLING_CURRENT_VERSION;
	s.ControlMask = THREAD_POWER_THROTTLING_EXECUTION_SPEED;
	SetThreadInformation(GetCurrentThread(), ThreadPowerThrottling, &s, sizeof(s));
}

NAPI_MODULE_INIT() {
	js_preload_dxil();
	js_high_qos();
	hl_shim::onOwned = js_own;
	// before the hook : they run in reverse order, js_release_page needs the function still alive
	js_present_init(env);
	napi_add_env_cleanup_hook(env, js_release_page, env);
	for( auto &p : hl_shim::registry() ) {
		napi_value f;
		napi_create_function(env, p.first.c_str(), NAPI_AUTO_LENGTH, p.second, nullptr, &f);
		napi_set_named_property(env, exports, p.first.c_str(), f);
	}
	return exports;
}
