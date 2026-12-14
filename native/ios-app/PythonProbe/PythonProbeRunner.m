#import "PythonProbeRunner.h"
#import <Python/Python.h>
#import <dispatch/dispatch.h>
#import <string.h>

static PythonProbeHostCall activeHostCall = nil;
static BOOL hostCallsEnabled = NO;
static BOOL runWasStarted = NO;
static NSUInteger inFlightHostCalls = 0;

static NSCondition *HostCallCondition(void) {
    static NSCondition *condition;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ condition = [NSCondition new]; });
    return condition;
}

static void StopHostCalls(void) {
    NSCondition *condition = HostCallCondition();
    [condition lock];
    hostCallsEnabled = NO;
    while (inFlightHostCalls > 0) [condition wait];
    activeHostCall = nil;
    [condition unlock];
}

static PyObject *PokiNativeCallTool(PyObject *self, PyObject *args) {
    const char *toolName = NULL;
    const char *argumentsJSON = NULL;
    if (!PyArg_ParseTuple(args, "ss", &toolName, &argumentsJSON)) return NULL;

    if (strcmp(toolName, "look") != 0 && strcmp(toolName, "do") != 0) {
        PyErr_SetString(PyExc_ValueError, "Only poki.look and poki.do are available in this prototype.");
        return NULL;
    }
    if (strlen(argumentsJSON) > 65536) {
        PyErr_SetString(PyExc_ValueError, "Poki host request exceeds the 64 KB limit.");
        return NULL;
    }

    NSString *name = [NSString stringWithUTF8String:toolName];
    NSString *request = [NSString stringWithUTF8String:argumentsJSON];
    if (!name || !request) {
        PyErr_SetString(PyExc_ValueError, "Poki host request contains invalid UTF-8.");
        return NULL;
    }
    NSCondition *condition = HostCallCondition();
    PythonProbeHostCall handler = nil;
    [condition lock];
    if (hostCallsEnabled && activeHostCall) {
        handler = [activeHostCall copy];
        inFlightHostCalls += 1;
    }
    [condition unlock];
    if (!handler) {
        PyErr_SetString(PyExc_RuntimeError, "The Python script is no longer allowed to call Poki tools.");
        return NULL;
    }

    NSString *response = nil;
    @try {
        response = handler(name, request);
    } @catch (NSException *exception) {
        (void)exception;
    } @finally {
        [condition lock];
        inFlightHostCalls -= 1;
        if (!hostCallsEnabled && inFlightHostCalls == 0) activeHostCall = nil;
        [condition broadcast];
        [condition unlock];
    }
    if (!response) {
        PyErr_SetString(PyExc_RuntimeError, "Poki did not return a tool response.");
        return NULL;
    }
    const char *responseUTF8 = response.UTF8String;
    if (!responseUTF8) {
        PyErr_SetString(PyExc_RuntimeError, "Poki returned invalid UTF-8.");
        return NULL;
    }
    return PyUnicode_FromString(responseUTF8);
}

static PyMethodDef pokiNativeMethods[] = {
    {"call_tool", PokiNativeCallTool, METH_VARARGS, "Call one of the two allowlisted Poki tools."},
    {NULL, NULL, 0, NULL}
};

static struct PyModuleDef pokiNativeModule = {
    PyModuleDef_HEAD_INIT,
    "poki_native",
    "Private native bridge for the Python proof of concept.",
    -1,
    pokiNativeMethods,
    NULL, NULL, NULL, NULL
};

PyMODINIT_FUNC PyInit_poki_native(void) {
    return PyModule_Create(&pokiNativeModule);
}

static const char *pokiBootstrapSource =
"import json as _json\n"
"import sys as _sys\n"
"import io as _io\n"
"import poki_native as _native\n"
"_poki_output = _io.StringIO()\n"
"_sys.stdout = _poki_output\n"
"_sys.stderr = _poki_output\n"
"def _call(_name, _arguments):\n"
"    _raw = _native.call_tool(_name, _json.dumps(_arguments, ensure_ascii=False))\n"
"    _result = _json.loads(_raw)\n"
"    if not isinstance(_result, dict):\n"
"        raise RuntimeError('Poki returned a malformed tool response')\n"
"    if not _result.get('ok', False):\n"
"        raise RuntimeError(_result.get('text') or 'Poki tool call failed')\n"
"    return _result\n"
"def look(*, full=False):\n"
"    return _call('look', {'picture': False, 'full': bool(full)})\n"
"def do(actions, intent, *, app=None, finish=False, full=False, note=None):\n"
"    if not isinstance(actions, list):\n"
"        raise TypeError('actions must be a list')\n"
"    if len(actions) > 20:\n"
"        raise ValueError('A single poki.do call may contain at most 20 actions')\n"
"    if not isinstance(intent, str) or not intent.strip():\n"
"        raise ValueError('poki.do requires a non-empty intent')\n"
"    if app is not None and not isinstance(app, (str, bool)):\n"
"        raise TypeError('app must be a string, bool, or None')\n"
"    if note is not None and not isinstance(note, str):\n"
"        raise TypeError('note must be a string or None')\n"
"    _arguments = {'actions': actions, 'intent': intent, 'picture': False, 'full': bool(full)}\n"
"    if app is not None:\n"
"        _arguments['app'] = app\n"
"    if finish:\n"
"        _arguments['finish'] = True\n"
"    if note is not None:\n"
"        _arguments['note'] = note\n"
"    return _call('do', _arguments)\n";

@implementation PythonProbeRunner

+ (NSString *)jsonForError:(NSString *)message {
    NSDictionary *payload = @{ @"ok": @NO, @"error": message };
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingSortedKeys error:nil];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"{\"ok\":false,\"error\":\"JSON serialization failed\"}";
}

+ (BOOL)hasRun {
    @synchronized (self) { return runWasStarted || Py_IsInitialized(); }
}

+ (NSString *)bundledProbeScript {
    NSURL *scriptURL = [NSBundle.mainBundle URLForResource:@"probe_builtin" withExtension:@"py"];
    NSError *readError = nil;
    NSString *source = scriptURL ? [NSString stringWithContentsOfURL:scriptURL encoding:NSUTF8StringEncoding error:&readError] : nil;
    return source ?: @"import poki\nresult = poki.look()\nprint(result['text'])\n";
}

+ (NSString *)runScript:(NSString *)source hostCall:(PythonProbeHostCall)hostCall {
    if ([NSThread isMainThread]) return [self jsonForError:@"The Python interpreter must run off the main thread"];
    NSData *sourceData = [source dataUsingEncoding:NSUTF8StringEncoding];
    if (!sourceData || sourceData.length > 20000 ||
        (sourceData.length > 0 && memchr(sourceData.bytes, '\0', sourceData.length) != NULL)) {
        return [self jsonForError:@"Script must be valid UTF-8, contain no NUL bytes, and fit within 20,000 UTF-8 bytes"];
    }
    const char *sourceUTF8 = source.UTF8String;
    if (!sourceUTF8) return [self jsonForError:@"Could not encode the script as UTF-8"];
    NSString *home = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"python" isDirectory:YES].path;
    if (![[NSFileManager defaultManager] fileExistsAtPath:[home stringByAppendingPathComponent:@"lib"]]) {
        return [self jsonForError:@"Bundled CPython runtime is missing"];
    }
    @synchronized (self) {
        if (runWasStarted || Py_IsInitialized()) {
            return [self jsonForError:@"The Python prototype supports one run per app process; close and reopen Poki to run another script"];
        }
        runWasStarted = YES;
    }
    NSCondition *condition = HostCallCondition();
    [condition lock];
    activeHostCall = [hostCall copy];
    hostCallsEnabled = YES;
    inFlightHostCalls = 0;
    [condition unlock];

    if (PyImport_AppendInittab("poki_native", &PyInit_poki_native) == -1) {
        StopHostCalls();
        return [self jsonForError:@"Could not register the Poki host bridge"];
    }

    PyPreConfig preconfig;
    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    PyStatus status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) {
        StopHostCalls();
        return [self jsonForError:[NSString stringWithUTF8String:status.err_msg ?: "Python pre-initialization failed"]];
    }

    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.parse_argv = 0;
    config.write_bytecode = 0;
    config.buffered_stdio = 0;
    config.install_signal_handlers = 0;
    config.use_environment = 0;
    wchar_t *wideHome = Py_DecodeLocale(home.UTF8String, NULL);
    if (!wideHome) {
        PyConfig_Clear(&config);
        StopHostCalls();
        return [self jsonForError:@"Could not encode the bundled Python home path"];
    }
    status = PyConfig_SetString(&config, &config.home, wideHome);
    PyMem_RawFree(wideHome);
    if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        StopHostCalls();
        return [self jsonForError:[NSString stringWithUTF8String:status.err_msg ?: "Python initialization failed"]];
    }

    PyObject *pokiModule = PyImport_AddModule("poki");
    PyObject *pokiGlobals = pokiModule ? PyModule_GetDict(pokiModule) : NULL;
    PyObject *bootstrap = pokiGlobals ? PyRun_StringFlags(pokiBootstrapSource, Py_file_input, pokiGlobals, pokiGlobals, NULL) : NULL;
    PyObject *capture = (bootstrap && pokiModule) ? PyObject_GetAttrString(pokiModule, "_poki_output") : NULL;

    PyObject *mainModule = PyImport_AddModule("__main__");
    PyObject *mainGlobals = mainModule ? PyModule_GetDict(mainModule) : NULL;
    PyObject *executed = (bootstrap && mainGlobals) ? PyRun_StringFlags(sourceUTF8, Py_file_input, mainGlobals, mainGlobals, NULL) : NULL;
    StopHostCalls();

    NSString *errorMessage = nil;
    if (!bootstrap || !executed) {
        PyObject *type = NULL, *value = NULL, *traceback = NULL;
        PyErr_Fetch(&type, &value, &traceback);
        PyErr_NormalizeException(&type, &value, &traceback);
        PyObject *text = value ? PyObject_Str(value) : NULL;
        const char *errorText = text ? PyUnicode_AsUTF8(text) : NULL;
        errorMessage = errorText ? [NSString stringWithUTF8String:errorText] : @"Python script execution failed";
        Py_XDECREF(text);
        if (type || value || traceback) {
            PyErr_Restore(type, value, traceback);
            PyErr_Print();
        }
    }

    NSString *output = @"";
    if (capture) {
        PyObject *capturedValue = PyObject_CallMethod(capture, "getvalue", NULL);
        const char *capturedUTF8 = capturedValue ? PyUnicode_AsUTF8(capturedValue) : NULL;
        if (capturedUTF8) output = [NSString stringWithUTF8String:capturedUTF8] ?: @"";
        Py_XDECREF(capturedValue);
    }
    if (output.length > 8192) output = [[output substringToIndex:8192] stringByAppendingString:@"\n[output truncated at 8,192 characters]"];

    NSMutableDictionary *result = [@{
        @"ok": @(executed != NULL),
        @"runtime": [NSString stringWithUTF8String:Py_GetVersion()] ?: @"CPython",
        @"output": output,
    } mutableCopy];
    if (errorMessage.length) result[@"error"] = errorMessage;

    PyObject *payload = (executed && mainGlobals) ? PyDict_GetItemString(mainGlobals, "probe_payload") : NULL;
    if (payload) {
        PyObject *jsonModule = PyImport_ImportModule("json");
        PyObject *dumps = jsonModule ? PyObject_GetAttrString(jsonModule, "dumps") : NULL;
        PyObject *jsonText = dumps ? PyObject_CallFunctionObjArgs(dumps, payload, NULL) : NULL;
        const char *jsonUTF8 = jsonText ? PyUnicode_AsUTF8(jsonText) : NULL;
        if (jsonUTF8) {
            NSData *payloadData = [[NSString stringWithUTF8String:jsonUTF8] dataUsingEncoding:NSUTF8StringEncoding];
            id decoded = payloadData ? [NSJSONSerialization JSONObjectWithData:payloadData options:NSJSONReadingFragmentsAllowed error:nil] : nil;
            if ([decoded isKindOfClass:[NSDictionary class]]) [result addEntriesFromDictionary:decoded];
        } else {
            PyErr_Clear();
        }
        Py_XDECREF(jsonText); Py_XDECREF(dumps); Py_XDECREF(jsonModule);
    }

    NSData *resultData = [NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:nil];
    NSString *jsonResult = resultData ? [[NSString alloc] initWithData:resultData encoding:NSUTF8StringEncoding] : [self jsonForError:@"Could not encode the Python result"];

    Py_XDECREF(capture);
    Py_XDECREF(bootstrap);
    Py_XDECREF(executed);
    return jsonResult;
}

@end
