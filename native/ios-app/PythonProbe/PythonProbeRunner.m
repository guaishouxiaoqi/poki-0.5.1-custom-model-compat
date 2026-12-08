#import "PythonProbeRunner.h"
#import <Python/Python.h>

@implementation PythonProbeRunner

+ (NSString *)jsonForError:(NSString *)message {
    NSDictionary *payload = @{ @"ok": @NO, @"error": message };
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingSortedKeys error:nil];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"{\"ok\":false,\"error\":\"JSON serialization failed\"}";
}

+ (NSString *)runBundledProbe {
    NSURL *scriptURL = [NSBundle.mainBundle URLForResource:@"probe_builtin" withExtension:@"py"];
    NSString *home = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"python" isDirectory:YES].path;
    if (!scriptURL || ![[NSFileManager defaultManager] fileExistsAtPath:[home stringByAppendingPathComponent:@"lib"]]) {
        return [self jsonForError:@"Bundled CPython runtime or fixed probe script is missing"];
    }
    NSError *readError = nil;
    NSString *source = [NSString stringWithContentsOfURL:scriptURL encoding:NSUTF8StringEncoding error:&readError];
    if (!source) return [self jsonForError:readError.localizedDescription ?: @"Could not read bundled probe script"];
    if (Py_IsInitialized()) return [self jsonForError:@"Probe interpreter is already initialized; this prototype supports one run per process"];

    PyPreConfig preconfig;
    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    PyStatus status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) return [self jsonForError:[NSString stringWithUTF8String:status.err_msg ?: "Python pre-initialization failed"]];

    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.parse_argv = 0;
    config.write_bytecode = 0;
    config.buffered_stdio = 0;
    config.install_signal_handlers = 1;
    config.use_environment = 0;
    wchar_t *wideHome = Py_DecodeLocale(home.UTF8String, NULL);
    if (!wideHome) {
        PyConfig_Clear(&config);
        return [self jsonForError:@"Could not encode the bundled Python home path"];
    }
    status = PyConfig_SetString(&config, &config.home, wideHome);
    PyMem_RawFree(wideHome);
    if (!PyStatus_Exception(status)) status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) return [self jsonForError:[NSString stringWithUTF8String:status.err_msg ?: "Python initialization failed"]];

    PyObject *globals = PyDict_New();
    PyObject *builtins = PyEval_GetBuiltins();
    if (globals && builtins) PyDict_SetItemString(globals, "__builtins__", builtins);
    PyObject *executed = globals ? PyRun_StringFlags(source.UTF8String, Py_file_input, globals, globals, NULL) : NULL;
    PyObject *payload = executed ? PyDict_GetItemString(globals, "probe_payload") : NULL;
    PyObject *jsonModule = payload ? PyImport_ImportModule("json") : NULL;
    PyObject *dumps = jsonModule ? PyObject_GetAttrString(jsonModule, "dumps") : NULL;
    PyObject *jsonText = (dumps && payload) ? PyObject_CallFunctionObjArgs(dumps, payload, NULL) : NULL;
    const char *utf8 = jsonText ? PyUnicode_AsUTF8(jsonText) : NULL;
    NSString *result = utf8 ? [NSString stringWithUTF8String:utf8] : nil;
    if (!result) {
        PyObject *type = NULL, *value = NULL, *traceback = NULL;
        PyErr_Fetch(&type, &value, &traceback);
        PyErr_NormalizeException(&type, &value, &traceback);
        PyObject *text = value ? PyObject_Str(value) : NULL;
        const char *errorText = text ? PyUnicode_AsUTF8(text) : NULL;
        result = [self jsonForError:errorText ? [NSString stringWithUTF8String:errorText] : @"Bundled probe execution failed"];
        Py_XDECREF(text); Py_XDECREF(type); Py_XDECREF(value); Py_XDECREF(traceback);
    }
    Py_XDECREF(jsonText); Py_XDECREF(dumps); Py_XDECREF(jsonModule); Py_XDECREF(executed); Py_XDECREF(globals);
    return result;
}

@end
