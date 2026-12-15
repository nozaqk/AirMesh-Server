#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX

#include <windows.h>
#include <aclapi.h>
#include <bcrypt.h>
#include <sddl.h>
#include <shellapi.h>
#include <tlhelp32.h>

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <cwctype>
#include <filesystem>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace {

constexpr const wchar_t *kServiceName = L"AirMeshServer";
constexpr const wchar_t *kDisplayName = L"AirMesh Server";
constexpr const wchar_t *kServiceDescription = L"AirMesh local-first application Server background service.";
constexpr const wchar_t *kDefaultPipePath = L"\\\\.\\pipe\\airmesh-server-admin";
constexpr const wchar_t *kFirewallRuleName = L"AirMesh Server (Private LAN)";
constexpr ULONGLONG kMaxLogBytes = 10ULL * 1024ULL * 1024ULL;

struct CiWideLess {
    bool operator()(const std::wstring &a, const std::wstring &b) const {
        return CompareStringOrdinal(
            a.data(), static_cast<int>(a.size()),
            b.data(), static_cast<int>(b.size()),
            TRUE
        ) == CSTR_LESS_THAN;
    }
};

std::string wideToUtf8(const std::wstring &w) {
    if (w.empty()) return {};
    const int needed = WideCharToMultiByte(
        CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr
    );
    if (needed <= 0) return {};
    std::string out(static_cast<size_t>(needed), '\0');
    WideCharToMultiByte(
        CP_UTF8, 0, w.data(), static_cast<int>(w.size()), &out[0], needed, nullptr, nullptr
    );
    return out;
}

std::wstring utf8ToWide(const std::string &s) {
    if (s.empty()) return {};
    const int needed = MultiByteToWideChar(
        CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0
    );
    if (needed <= 0) return {};
    std::wstring out(static_cast<size_t>(needed), L'\0');
    MultiByteToWideChar(
        CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &out[0], needed
    );
    return out;
}

std::string trimAscii(const std::string &s) {
    size_t start = 0;
    while (start < s.size() && (s[start] == ' ' || s[start] == '\t' || s[start] == '\r' || s[start] == '\n')) {
        ++start;
    }
    size_t end = s.size();
    while (end > start && (s[end - 1] == ' ' || s[end - 1] == '\t' || s[end - 1] == '\r' || s[end - 1] == '\n')) {
        --end;
    }
    return s.substr(start, end - start);
}

std::string win32ErrorString(DWORD code) {
    LPWSTR buf = nullptr;
    const DWORD flags = FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS;
    const DWORD len = FormatMessageW(
        flags, nullptr, code, MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),
        reinterpret_cast<LPWSTR>(&buf), 0, nullptr
    );
    std::string text;
    if (len > 0 && buf != nullptr) {
        text = trimAscii(wideToUtf8(std::wstring(buf, len)));
    }
    if (buf != nullptr) {
        LocalFree(buf);
    }
    if (text.empty()) {
        return "Win32 error " + std::to_string(code);
    }
    return "Win32 error " + std::to_string(code) + " (" + text + ")";
}

std::wstring getModulePath() {
    std::wstring buf(MAX_PATH, L'\0');
    for (;;) {
        const DWORD copied = GetModuleFileNameW(nullptr, &buf[0], static_cast<DWORD>(buf.size()));
        if (copied == 0) return L"";
        if (copied < buf.size() - 1) {
            buf.resize(copied);
            return buf;
        }
        if (buf.size() >= 32768) return L"";
        buf.resize(buf.size() * 2, L'\0');
    }
}

std::wstring getEnvVarWide(const wchar_t *name, const std::wstring &fallback = L"") {
    const DWORD needed = GetEnvironmentVariableW(name, nullptr, 0);
    if (needed == 0) return fallback;
    std::wstring val(needed, L'\0');
    const DWORD copied = GetEnvironmentVariableW(name, &val[0], needed);
    if (copied == 0) return fallback;
    val.resize(copied);
    return val;
}

std::wstring normalizeDirPath(const std::wstring &raw) {
    if (raw.empty()) return L"";
    std::error_code ec;
    std::wstring cleaned = std::filesystem::path(raw).lexically_normal().wstring();
    while (cleaned.size() > 3 && (cleaned.back() == L'\\' || cleaned.back() == L'/')) {
        cleaned.pop_back();
    }
    return cleaned;
}

void ensureParentDirectory(const std::wstring &filePath) {
    std::error_code ec;
    const auto parent = std::filesystem::path(filePath).parent_path();
    if (!parent.empty()) {
        std::filesystem::create_directories(parent, ec);
    }
}

void rotateLogIfNeeded(const std::wstring &logFile) {
    WIN32_FILE_ATTRIBUTE_DATA fad{};
    if (!GetFileAttributesExW(logFile.c_str(), GetFileExInfoStandard, &fad)) {
        return;
    }
    const ULONGLONG sz = (static_cast<ULONGLONG>(fad.nFileSizeHigh) << 32) | fad.nFileSizeLow;
    if (sz < kMaxLogBytes) {
        return;
    }
    const std::wstring rotated = logFile + L".1";
    MoveFileExW(logFile.c_str(), rotated.c_str(), MOVEFILE_REPLACE_EXISTING);
}

void appendRawFileShared(const std::wstring &filePath, const char *data, DWORD len) {
    if (filePath.empty() || data == nullptr || len == 0) return;
    ensureParentDirectory(filePath);
    rotateLogIfNeeded(filePath);
    HANDLE hFile = CreateFileW(
        filePath.c_str(),
        FILE_APPEND_DATA,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_ALWAYS,
        FILE_ATTRIBUTE_NORMAL,
        nullptr
    );
    if (hFile == INVALID_HANDLE_VALUE) {
        return;
    }
    DWORD written = 0;
    WriteFile(hFile, data, len, &written, nullptr);
    CloseHandle(hFile);
}

class Logger {
public:
    void configure(const std::wstring &wrapperLog, const std::wstring &installerLog, bool consoleOutput) {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_wrapperLog = wrapperLog;
        m_installerLog = installerLog;
        m_console = consoleOutput;
    }

    void info(const std::string &msg) { write("INFO", msg, false); }
    void warn(const std::string &msg) { write("WARN", msg, false); }
    void error(const std::string &msg) { write("ERROR", msg, true); }

private:
    void write(const char *level, const std::string &msg, bool isErr) {
        SYSTEMTIME st{};
        GetLocalTime(&st);
        char prefix[96];
        std::snprintf(
            prefix, sizeof(prefix),
            "%04u-%02u-%02u %02u:%02u:%02u.%03u [pid=%lu] %-5s - ",
            st.wYear, st.wMonth, st.wDay,
            st.wHour, st.wMinute, st.wSecond, st.wMilliseconds,
            static_cast<unsigned long>(GetCurrentProcessId()),
            level
        );
        std::string line = std::string(prefix) + msg + "\r\n";

        std::lock_guard<std::mutex> lock(m_mutex);
        if (!m_wrapperLog.empty()) {
            appendRawFileShared(m_wrapperLog, line.data(), static_cast<DWORD>(line.size()));
        }
        if (!m_installerLog.empty()) {
            appendRawFileShared(m_installerLog, line.data(), static_cast<DWORD>(line.size()));
        }
        if (m_console) {
            FILE *stream = isErr ? stderr : stdout;
            std::fwrite(line.data(), 1, line.size(), stream);
            std::fflush(stream);
        }
    }

    std::mutex m_mutex;
    std::wstring m_wrapperLog;
    std::wstring m_installerLog;
    bool m_console = false;
};

Logger g_log;

std::string base64Encode(const unsigned char *bytes, size_t len) {
    static constexpr char kTable[] =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::string out;
    out.reserve(((len + 2) / 3) * 4);
    for (size_t i = 0; i < len; i += 3) {
        const unsigned int b0 = bytes[i];
        const unsigned int b1 = (i + 1 < len) ? bytes[i + 1] : 0U;
        const unsigned int b2 = (i + 2 < len) ? bytes[i + 2] : 0U;
        const unsigned int triple = (b0 << 16) | (b1 << 8) | b2;
        out.push_back(kTable[(triple >> 18) & 0x3F]);
        out.push_back(kTable[(triple >> 12) & 0x3F]);
        out.push_back((i + 1 < len) ? kTable[(triple >> 6) & 0x3F] : '=');
        out.push_back((i + 2 < len) ? kTable[triple & 0x3F] : '=');
    }
    return out;
}

bool generateTokenSecret(std::string *outSecret) {
    unsigned char bytes[48]{};
    const NTSTATUS status = BCryptGenRandom(
        nullptr, bytes, sizeof(bytes), BCRYPT_USE_SYSTEM_PREFERRED_RNG
    );
    if (status != 0) {
        return false;
    }
    *outSecret = base64Encode(bytes, sizeof(bytes));
    return true;
}

bool applyRestrictedAcl(const std::wstring &targetPath, bool isDirectory, std::string *errOut) {
    const DWORD attrs = GetFileAttributesW(targetPath.c_str());
    if (attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_READONLY) != 0) {
        SetFileAttributesW(targetPath.c_str(), attrs & ~FILE_ATTRIBUTE_READONLY);
    }

    // Grant Full Control exclusively to NT AUTHORITY\SYSTEM (SY) and BUILTIN\Administrators (BA).
    const wchar_t *sddl = isDirectory
        ? L"D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)"
        : L"D:P(A;;FA;;;SY)(A;;FA;;;BA)";

    PSECURITY_DESCRIPTOR pSD = nullptr;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl, SDDL_REVISION_1, &pSD, nullptr)) {
        if (errOut) *errOut = "ConvertStringSecurityDescriptor failed: " + win32ErrorString(GetLastError());
        return false;
    }

    PACL pDacl = nullptr;
    BOOL present = FALSE;
    BOOL defaulted = FALSE;
    if (!GetSecurityDescriptorDacl(pSD, &present, &pDacl, &defaulted) || !present) {
        const DWORD err = GetLastError();
        LocalFree(pSD);
        if (errOut) *errOut = "GetSecurityDescriptorDacl failed: " + win32ErrorString(err);
        return false;
    }

    const DWORD res = SetNamedSecurityInfoW(
        const_cast<LPWSTR>(targetPath.c_str()),
        SE_FILE_OBJECT,
        DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION,
        nullptr,
        nullptr,
        pDacl,
        nullptr
    );
    LocalFree(pSD);
    if (res != ERROR_SUCCESS) {
        if (errOut) *errOut = "SetNamedSecurityInfoW failed: " + win32ErrorString(res);
        return false;
    }
    return true;
}

bool readFileBytesShared(const std::wstring &path, std::vector<unsigned char> *out) {
    HANDLE hFile = CreateFileW(
        path.c_str(),
        GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        nullptr
    );
    if (hFile == INVALID_HANDLE_VALUE) {
        return false;
    }
    LARGE_INTEGER sz{};
    if (!GetFileSizeEx(hFile, &sz) || sz.QuadPart < 0 || sz.QuadPart > 16 * 1024 * 1024) {
        CloseHandle(hFile);
        return false;
    }
    out->resize(static_cast<size_t>(sz.QuadPart));
    DWORD total = 0;
    while (total < out->size()) {
        DWORD chunk = 0;
        if (!ReadFile(hFile, out->data() + total, static_cast<DWORD>(out->size() - total), &chunk, nullptr) || chunk == 0) {
            break;
        }
        total += chunk;
    }
    out->resize(total);
    CloseHandle(hFile);
    return true;
}

std::string decodeEnvBytesNormalized(const std::vector<unsigned char> &raw, bool *hadBom) {
    *hadBom = false;
    if (raw.size() >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF) {
        *hadBom = true;
        return std::string(reinterpret_cast<const char *>(raw.data() + 3), raw.size() - 3);
    }
    if (raw.size() >= 2 && raw[0] == 0xFF && raw[1] == 0xFE) {
        *hadBom = true;
        const size_t wcharCount = (raw.size() - 2) / 2;
        std::wstring w(wcharCount, L'\0');
        std::memcpy(&w[0], raw.data() + 2, wcharCount * 2);
        return wideToUtf8(w);
    }
    if (raw.size() >= 2 && raw[0] == 0xFE && raw[1] == 0xFF) {
        *hadBom = true;
        const size_t wcharCount = (raw.size() - 2) / 2;
        std::wstring w(wcharCount, L'\0');
        for (size_t i = 0; i < wcharCount; ++i) {
            const unsigned char hi = raw[2 + i * 2];
            const unsigned char lo = raw[2 + i * 2 + 1];
            w[i] = static_cast<wchar_t>((static_cast<unsigned short>(hi) << 8) | lo);
        }
        return wideToUtf8(w);
    }
    return std::string(reinterpret_cast<const char *>(raw.data()), raw.size());
}

bool writeTextFileAtomicUtf8(const std::wstring &path, const std::string &content, std::string *errOut) {
    const std::wstring tmpPath = path + L".tmp." + std::to_wstring(GetCurrentProcessId());
    HANDLE hTmp = CreateFileW(
        tmpPath.c_str(),
        GENERIC_WRITE,
        FILE_SHARE_READ,
        nullptr,
        CREATE_ALWAYS,
        FILE_ATTRIBUTE_NORMAL,
        nullptr
    );
    if (hTmp == INVALID_HANDLE_VALUE) {
        if (errOut) *errOut = "CreateFileW(tmp) failed: " + win32ErrorString(GetLastError());
        return false;
    }
    DWORD written = 0;
    const BOOL ok = WriteFile(hTmp, content.data(), static_cast<DWORD>(content.size()), &written, nullptr);
    const DWORD writeErr = GetLastError();
    FlushFileBuffers(hTmp);
    CloseHandle(hTmp);
    if (!ok || written != content.size()) {
        DeleteFileW(tmpPath.c_str());
        if (errOut) *errOut = "WriteFile(tmp) failed: " + win32ErrorString(writeErr);
        return false;
    }

    if (!MoveFileExW(tmpPath.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        const DWORD moveErr = GetLastError();
        DeleteFileW(tmpPath.c_str());
        if (errOut) *errOut = "MoveFileExW(server.env) failed: " + win32ErrorString(moveErr);
        return false;
    }
    return true;
}

bool ensureDataAndProtectedEnv(const std::wstring &dataDir) {
    std::error_code ec;
    std::filesystem::create_directories(dataDir, ec);
    std::filesystem::create_directories(std::filesystem::path(dataDir) / L"logs", ec);
    std::filesystem::create_directories(std::filesystem::path(dataDir) / L"service-logs", ec);

    std::string aclErr;
    if (!applyRestrictedAcl(dataDir, true, &aclErr)) {
        g_log.warn("Could not update data directory ACL on " + wideToUtf8(dataDir) + ": " + aclErr);
    }

    const std::wstring envFile = (std::filesystem::path(dataDir) / L"server.env").wstring();
    const DWORD existingAttrs = GetFileAttributesW(envFile.c_str());
    const bool envExists = (existingAttrs != INVALID_FILE_ATTRIBUTES && (existingAttrs & FILE_ATTRIBUTE_DIRECTORY) == 0);

    if (envExists) {
        // Ensure Administrators and SYSTEM can read/write an inherited or upgraded server.env before opening it.
        std::string envAclErr;
        if (!applyRestrictedAcl(envFile, false, &envAclErr)) {
            g_log.warn("Pre-read ACL repair on server.env reported: " + envAclErr);
        }
    }

    std::vector<std::pair<std::string, std::string>> entries;
    auto findEntry = [&](const std::string &key) -> std::string * {
        for (auto &kv : entries) {
            if (kv.first == key) return &kv.second;
        }
        return nullptr;
    };
    auto setEntry = [&](const std::string &key, const std::string &val) {
        if (std::string *existing = findEntry(key)) {
            *existing = val;
        } else {
            entries.emplace_back(key, val);
        }
    };

    bool needsWrite = !envExists;
    if (envExists) {
        std::vector<unsigned char> raw;
        if (!readFileBytesShared(envFile, &raw)) {
            g_log.error("Failed to read existing server.env: " + win32ErrorString(GetLastError()));
            return false;
        }
        bool hadBom = false;
        const std::string text = decodeEnvBytesNormalized(raw, &hadBom);
        if (hadBom) {
            needsWrite = true;
        }
        size_t pos = 0;
        while (pos < text.size()) {
            size_t end = text.find('\n', pos);
            if (end == std::string::npos) end = text.size();
            std::string line = trimAscii(text.substr(pos, end - pos));
            pos = end + 1;
            if (line.empty() || line[0] == '#') continue;
            const size_t eq = line.find('=');
            if (eq != std::string::npos && eq > 0) {
                std::string k = trimAscii(line.substr(0, eq));
                std::string v = trimAscii(line.substr(eq + 1));
                if (!k.empty()) {
                    setEntry(k, v);
                }
            }
        }
    }

    const std::string *secretPtr = findEntry("AIRMESH_TOKEN_SECRET");
    if (secretPtr == nullptr || secretPtr->size() < 32 ||
        secretPtr->find("replace-with-a-long-random-secret") != std::string::npos) {
        std::string newSecret;
        if (!generateTokenSecret(&newSecret)) {
            g_log.error("BCryptGenRandom failed while generating AIRMESH_TOKEN_SECRET.");
            return false;
        }
        setEntry("AIRMESH_TOKEN_SECRET", newSecret);
        needsWrite = true;
    }

    const std::pair<const char *, std::string> defaults[] = {
        {"AIRMESH_HOST", "0.0.0.0"},
        {"AIRMESH_PORT", "8787"},
        {"AIRMESH_DISPLAY_NAME", "AirMesh Local Server"},
        {"AIRMESH_USE_OS_DATA_DIR", "true"},
        {"AIRMESH_DATA_DIR", wideToUtf8(dataDir)},
        {"AIRMESH_DEPLOYMENT_MODE", "self-hosted"},
        {"AIRMESH_NETWORK_MODE", "lan"}
    };
    for (const auto &def : defaults) {
        if (findEntry(def.first) == nullptr) {
            setEntry(def.first, def.second);
            needsWrite = true;
        }
    }

    if (needsWrite) {
        std::string serialized;
        for (const auto &kv : entries) {
            serialized += kv.first + "=" + kv.second + "\r\n";
        }
        std::string writeErr;
        if (!writeTextFileAtomicUtf8(envFile, serialized, &writeErr)) {
            g_log.error("Failed to write protected server.env at " + wideToUtf8(envFile) + ": " + writeErr);
            return false;
        }
        g_log.info("Initialized/updated protected configuration at " + wideToUtf8(envFile));
    }

    if (!applyRestrictedAcl(envFile, false, &aclErr)) {
        g_log.error("Could not restrict ACL on server.env: " + aclErr);
        return false;
    }
    return true;
}

bool isIpcPipeReady(const wchar_t *pipePath) {
    if (WaitNamedPipeW(pipePath, 150)) {
        return true;
    }
    const DWORD err = GetLastError();
    return err == ERROR_SEM_TIMEOUT || err == ERROR_PIPE_BUSY;
}

std::vector<std::string> readTailLinesUtf8(const std::wstring &path, size_t maxLines) {
    std::vector<unsigned char> raw;
    if (!readFileBytesShared(path, &raw) || raw.empty()) {
        return {};
    }
    bool hadBom = false;
    const std::string text = decodeEnvBytesNormalized(raw, &hadBom);
    std::vector<std::string> lines;
    size_t pos = 0;
    while (pos < text.size()) {
        size_t end = text.find('\n', pos);
        if (end == std::string::npos) end = text.size();
        std::string line = trimAscii(text.substr(pos, end - pos));
        pos = end + 1;
        if (!line.empty()) {
            lines.push_back(std::move(line));
        }
    }
    if (lines.size() > maxLines) {
        lines.erase(lines.begin(), lines.begin() + static_cast<ptrdiff_t>(lines.size() - maxLines));
    }
    return lines;
}

void dumpStartupFailureDiagnostics(const std::wstring &dataDir) {
    const std::wstring logFiles[] = {
        (std::filesystem::path(dataDir) / L"logs" / L"airmesh-server.log").wstring(),
        (std::filesystem::path(dataDir) / L"service-logs" / L"AirMeshServer.err.log").wstring(),
        (std::filesystem::path(dataDir) / L"service-logs" / L"AirMeshServer.out.log").wstring(),
        (std::filesystem::path(dataDir) / L"service-logs" / L"AirMeshServer.wrapper.log").wstring()
    };
    for (const auto &lf : logFiles) {
        const auto tail = readTailLinesUtf8(lf, 40);
        if (!tail.empty()) {
            g_log.error("---- Tail of " + wideToUtf8(lf) + " ----");
            for (const auto &line : tail) {
                g_log.error("  " + line);
            }
        }
    }
}

bool queryScmServiceStatus(SERVICE_STATUS_PROCESS *outSsp, bool *outExists) {
    *outExists = false;
    SC_HANDLE hScm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
    if (!hScm) return false;
    SC_HANDLE hSvc = OpenServiceW(hScm, kServiceName, SERVICE_QUERY_STATUS);
    if (!hSvc) {
        const DWORD err = GetLastError();
        CloseServiceHandle(hScm);
        if (err == ERROR_SERVICE_DOES_NOT_EXIST) {
            return true;
        }
        return false;
    }
    *outExists = true;
    DWORD bytesNeeded = 0;
    const BOOL ok = QueryServiceStatusEx(
        hSvc, SC_STATUS_PROCESS_INFO,
        reinterpret_cast<LPBYTE>(outSsp), sizeof(SERVICE_STATUS_PROCESS),
        &bytesNeeded
    );
    CloseServiceHandle(hSvc);
    CloseServiceHandle(hScm);
    return ok != FALSE;
}

bool stopServiceAndWait(const std::wstring &installDir, DWORD timeoutMs) {
    SC_HANDLE hScm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
    if (!hScm) {
        g_log.error("OpenSCManagerW failed during stop: " + win32ErrorString(GetLastError()));
        return false;
    }
    SC_HANDLE hSvc = OpenServiceW(hScm, kServiceName, SERVICE_STOP | SERVICE_QUERY_STATUS);
    if (!hSvc) {
        const DWORD err = GetLastError();
        CloseServiceHandle(hScm);
        if (err == ERROR_SERVICE_DOES_NOT_EXIST) {
            g_log.info("Service AirMeshServer is not installed; nothing to stop in SCM.");
            return true;
        }
        g_log.error("OpenServiceW failed during stop: " + win32ErrorString(err));
        return false;
    }

    SERVICE_STATUS_PROCESS ssp{};
    DWORD bytesNeeded = 0;
    if (QueryServiceStatusEx(hSvc, SC_STATUS_PROCESS_INFO, reinterpret_cast<LPBYTE>(&ssp), sizeof(ssp), &bytesNeeded)) {
        if (ssp.dwCurrentState == SERVICE_STOPPED) {
            CloseServiceHandle(hSvc);
            CloseServiceHandle(hScm);
            return true;
        }
        if (ssp.dwCurrentState != SERVICE_STOP_PENDING) {
            g_log.info("Sending SERVICE_CONTROL_STOP to AirMeshServer (pid=" + std::to_string(ssp.dwProcessId) + ")...");
            SERVICE_STATUS ignored{};
            if (!ControlService(hSvc, SERVICE_CONTROL_STOP, &ignored)) {
                const DWORD err = GetLastError();
                if (err != ERROR_SERVICE_NOT_ACTIVE && err != ERROR_SHUTDOWN_IN_PROGRESS) {
                    g_log.warn("ControlService(STOP) returned: " + win32ErrorString(err));
                }
            }
        }
    }

    const ULONGLONG deadline = GetTickCount64() + timeoutMs;
    while (GetTickCount64() < deadline) {
        if (!QueryServiceStatusEx(hSvc, SC_STATUS_PROCESS_INFO, reinterpret_cast<LPBYTE>(&ssp), sizeof(ssp), &bytesNeeded)) {
            break;
        }
        if (ssp.dwCurrentState == SERVICE_STOPPED) {
            g_log.info("Service AirMeshServer reached SERVICE_STOPPED.");
            CloseServiceHandle(hSvc);
            CloseServiceHandle(hScm);
            return true;
        }
        Sleep(250);
    }

    // Force-terminate service host PID if SCM stop timed out.
    if (ssp.dwProcessId != 0 && ssp.dwProcessId != GetCurrentProcessId()) {
        g_log.warn("Service stop timed out; force-terminating service host pid=" + std::to_string(ssp.dwProcessId));
        HANDLE hProc = OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, ssp.dwProcessId);
        if (hProc) {
            TerminateProcess(hProc, 0);
            WaitForSingleObject(hProc, 5000);
            CloseHandle(hProc);
        }
    }

    for (int i = 0; i < 20; ++i) {
        if (QueryServiceStatusEx(hSvc, SC_STATUS_PROCESS_INFO, reinterpret_cast<LPBYTE>(&ssp), sizeof(ssp), &bytesNeeded) &&
            ssp.dwCurrentState == SERVICE_STOPPED) {
            CloseServiceHandle(hSvc);
            CloseServiceHandle(hScm);
            return true;
        }
        Sleep(250);
    }

    CloseServiceHandle(hSvc);
    CloseServiceHandle(hScm);
    g_log.error("Service AirMeshServer did not transition to SERVICE_STOPPED.");
    return false;
}

void runNetshBestEffort(const std::wstring &args) {
    const std::wstring sysDir = getEnvVarWide(L"SystemRoot", L"C:\\Windows") + L"\\System32\\netsh.exe";
    std::wstring cmdLine = L"\"" + sysDir + L"\" " + args;
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    if (!CreateProcessW(
            sysDir.c_str(),
            &cmdLine[0],
            nullptr,
            nullptr,
            FALSE,
            CREATE_NO_WINDOW,
            nullptr,
            nullptr,
            &si,
            &pi)) {
        g_log.warn("Could not start netsh.exe for firewall configuration (non-fatal): " + win32ErrorString(GetLastError()));
        return;
    }
    WaitForSingleObject(pi.hProcess, 10000);
    DWORD exitCode = 0;
    GetExitCodeProcess(pi.hProcess, &exitCode);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    if (exitCode != 0) {
        g_log.warn("netsh firewall command returned non-zero code " + std::to_string(exitCode) + " (non-fatal).");
    }
}

void configurePrivateFirewallBestEffort(bool enable) {
    runNetshBestEffort(std::wstring(L"advfirewall firewall delete rule name=\"") + kFirewallRuleName + L"\"");
    if (enable) {
        runNetshBestEffort(
            std::wstring(L"advfirewall firewall add rule name=\"") + kFirewallRuleName +
            L"\" dir=in action=allow protocol=TCP localport=8787-8790 profile=private enable=yes"
        );
    }
}

void configureServiceRecoveryAndMetadata(SC_HANDLE hSvc) {
    SERVICE_DESCRIPTIONW desc{};
    desc.lpDescription = const_cast<LPWSTR>(kServiceDescription);
    ChangeServiceConfig2W(hSvc, SERVICE_CONFIG_DESCRIPTION, &desc);

    SERVICE_DELAYED_AUTO_START_INFO delayed{};
    delayed.fDelayedAutostart = FALSE;
    ChangeServiceConfig2W(hSvc, SERVICE_CONFIG_DELAYED_AUTO_START_INFO, &delayed);

    SC_ACTION actions[3]{};
    actions[0].Type = SC_ACTION_RESTART;
    actions[0].Delay = 5000;
    actions[1].Type = SC_ACTION_RESTART;
    actions[1].Delay = 10000;
    actions[2].Type = SC_ACTION_RESTART;
    actions[2].Delay = 30000;

    SERVICE_FAILURE_ACTIONSW sfa{};
    sfa.dwResetPeriod = 3600;
    sfa.lpRebootMsg = nullptr;
    sfa.lpCommand = nullptr;
    sfa.cActions = 3;
    sfa.lpsaActions = actions;
    ChangeServiceConfig2W(hSvc, SERVICE_CONFIG_FAILURE_ACTIONS, &sfa);

    SERVICE_FAILURE_ACTIONS_FLAG flag{};
    flag.fFailureActionsOnNonCrashFailures = TRUE;
    ChangeServiceConfig2W(hSvc, SERVICE_CONFIG_FAILURE_ACTIONS_FLAG, &flag);
}

bool startServiceAndWaitReady(const std::wstring &dataDir, DWORD timeoutMs) {
    SC_HANDLE hScm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
    if (!hScm) {
        g_log.error("OpenSCManagerW failed during start: " + win32ErrorString(GetLastError()));
        return false;
    }
    SC_HANDLE hSvc = OpenServiceW(hScm, kServiceName, SERVICE_START | SERVICE_QUERY_STATUS);
    if (!hSvc) {
        const DWORD err = GetLastError();
        CloseServiceHandle(hScm);
        g_log.error("OpenServiceW failed during start: " + win32ErrorString(err));
        return false;
    }

    SERVICE_STATUS_PROCESS ssp{};
    DWORD bytesNeeded = 0;
    if (QueryServiceStatusEx(hSvc, SC_STATUS_PROCESS_INFO, reinterpret_cast<LPBYTE>(&ssp), sizeof(ssp), &bytesNeeded) &&
        ssp.dwCurrentState != SERVICE_RUNNING && ssp.dwCurrentState != SERVICE_START_PENDING) {
        g_log.info("Starting Windows Service AirMeshServer...");
        if (!StartServiceW(hSvc, 0, nullptr)) {
            const DWORD err = GetLastError();
            if (err != ERROR_SERVICE_ALREADY_RUNNING) {
                g_log.error("StartServiceW failed: " + win32ErrorString(err));
                CloseServiceHandle(hSvc);
                CloseServiceHandle(hScm);
                dumpStartupFailureDiagnostics(dataDir);
                return false;
            }
        }
    }

    const ULONGLONG deadline = GetTickCount64() + timeoutMs;
    bool observedRunning = false;
    while (GetTickCount64() < deadline) {
        if (!QueryServiceStatusEx(hSvc, SC_STATUS_PROCESS_INFO, reinterpret_cast<LPBYTE>(&ssp), sizeof(ssp), &bytesNeeded)) {
            break;
        }
        if (ssp.dwCurrentState == SERVICE_RUNNING) {
            observedRunning = true;
            if (isIpcPipeReady(kDefaultPipePath)) {
                g_log.info("AirMeshServer is RUNNING (pid=" + std::to_string(ssp.dwProcessId) + ") and IPC pipe is ready.");
                CloseServiceHandle(hSvc);
                CloseServiceHandle(hScm);
                return true;
            }
        } else if (ssp.dwCurrentState == SERVICE_STOPPED && observedRunning) {
            g_log.error(
                "AirMeshServer stopped unexpectedly during startup (win32Exit=" +
                std::to_string(ssp.dwWin32ExitCode) + ", serviceExit=" +
                std::to_string(ssp.dwServiceSpecificExitCode) + ")."
            );
            CloseServiceHandle(hSvc);
            CloseServiceHandle(hScm);
            dumpStartupFailureDiagnostics(dataDir);
            return false;
        }
        Sleep(250);
    }

    const bool finalQuery = QueryServiceStatusEx(
        hSvc, SC_STATUS_PROCESS_INFO, reinterpret_cast<LPBYTE>(&ssp), sizeof(ssp), &bytesNeeded
    ) != FALSE;
    CloseServiceHandle(hSvc);
    CloseServiceHandle(hScm);

    if (finalQuery && ssp.dwCurrentState == SERVICE_RUNNING) {
        g_log.warn("AirMeshServer is RUNNING (pid=" + std::to_string(ssp.dwProcessId) + "), IPC pipe still warming up.");
        return true;
    }

    g_log.error("AirMeshServer failed to remain running within timeout.");
    dumpStartupFailureDiagnostics(dataDir);
    return false;
}

bool installOrUpdateService(const std::wstring &exePath, const std::wstring &installDir, const std::wstring &dataDir) {
    g_log.info("Installing/updating AirMesh Server service (installDir=" + wideToUtf8(installDir) + ", dataDir=" + wideToUtf8(dataDir) + ")");

    const std::wstring nodeExe = (std::filesystem::path(installDir) / L"runtime" / L"node.exe").wstring();
    const std::wstring serverJs = (std::filesystem::path(installDir) / L"server" / L"src" / L"server.js").wstring();
    if (GetFileAttributesW(nodeExe.c_str()) == INVALID_FILE_ATTRIBUTES) {
        g_log.error("Bundled Node.js runtime not found at " + wideToUtf8(nodeExe));
        return false;
    }
    if (GetFileAttributesW(serverJs.c_str()) == INVALID_FILE_ATTRIBUTES) {
        g_log.error("AirMesh Server entry point not found at " + wideToUtf8(serverJs));
        return false;
    }

    if (!stopServiceAndWait(installDir, 30000)) {
        g_log.error("Cannot update service configuration while the previous service is still running.");
        return false;
    }
    if (!ensureDataAndProtectedEnv(dataDir)) {
        return false;
    }

    const std::wstring binPath =
        L"\"" + exePath + L"\" --service --install-dir \"" + installDir + L"\" --data-dir \"" + dataDir + L"\"";

    SC_HANDLE hScm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT | SC_MANAGER_CREATE_SERVICE);
    if (!hScm) {
        g_log.error("OpenSCManagerW(SC_MANAGER_CREATE_SERVICE) failed: " + win32ErrorString(GetLastError()));
        return false;
    }

    SC_HANDLE hSvc = OpenServiceW(
        hScm, kServiceName,
        SERVICE_CHANGE_CONFIG | SERVICE_QUERY_STATUS | SERVICE_START
    );
    if (hSvc) {
        if (!ChangeServiceConfigW(
                hSvc,
                SERVICE_WIN32_OWN_PROCESS,
                SERVICE_AUTO_START,
                SERVICE_ERROR_NORMAL,
                binPath.c_str(),
                nullptr,
                nullptr,
                nullptr,
                L"LocalSystem",
                L"",
                kDisplayName)) {
            const DWORD err = GetLastError();
            CloseServiceHandle(hSvc);
            hSvc = nullptr;
            if (err == ERROR_SERVICE_MARKED_FOR_DELETE) {
                g_log.warn("Existing AirMeshServer is marked for deletion (1072); waiting for SCM handle release...");
                for (int i = 0; i < 40; ++i) {
                    Sleep(500);
                    SC_HANDLE probe = OpenServiceW(hScm, kServiceName, SERVICE_QUERY_STATUS);
                    if (!probe && GetLastError() == ERROR_SERVICE_DOES_NOT_EXIST) {
                        break;
                    }
                    if (probe) CloseServiceHandle(probe);
                }
            } else {
                g_log.error("ChangeServiceConfigW failed: " + win32ErrorString(err));
                CloseServiceHandle(hScm);
                return false;
            }
        } else {
            g_log.info("Updated existing AirMeshServer service configuration in-place.");
        }
    }

    if (!hSvc) {
        hSvc = CreateServiceW(
            hScm,
            kServiceName,
            kDisplayName,
            SERVICE_ALL_ACCESS,
            SERVICE_WIN32_OWN_PROCESS,
            SERVICE_AUTO_START,
            SERVICE_ERROR_NORMAL,
            binPath.c_str(),
            nullptr,
            nullptr,
            nullptr,
            L"LocalSystem",
            nullptr
        );
        if (!hSvc) {
            const DWORD err = GetLastError();
            CloseServiceHandle(hScm);
            g_log.error("CreateServiceW failed: " + win32ErrorString(err));
            return false;
        }
        g_log.info("Created AirMeshServer Windows Service.");
    }

    configureServiceRecoveryAndMetadata(hSvc);
    CloseServiceHandle(hSvc);
    CloseServiceHandle(hScm);

    configurePrivateFirewallBestEffort(true);
    return startServiceAndWaitReady(dataDir, 20000);
}

bool uninstallService(const std::wstring &installDir, const std::wstring &dataDir) {
    g_log.info("Uninstalling AirMesh Server service (preserving data at " + wideToUtf8(dataDir) + ")...");
    stopServiceAndWait(installDir, 25000);

    SC_HANDLE hScm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
    if (!hScm) {
        g_log.error("OpenSCManagerW failed during uninstall: " + win32ErrorString(GetLastError()));
        return false;
    }
    SC_HANDLE hSvc = OpenServiceW(hScm, kServiceName, DELETE | SERVICE_QUERY_STATUS);
    if (!hSvc) {
        const DWORD err = GetLastError();
        CloseServiceHandle(hScm);
        if (err == ERROR_SERVICE_DOES_NOT_EXIST) {
            configurePrivateFirewallBestEffort(false);
            g_log.info("Service AirMeshServer was already absent.");
            return true;
        }
        g_log.error("OpenServiceW(DELETE) failed: " + win32ErrorString(err));
        return false;
    }

    if (!DeleteService(hSvc)) {
        const DWORD err = GetLastError();
        if (err != ERROR_SERVICE_MARKED_FOR_DELETE) {
            g_log.error("DeleteService failed: " + win32ErrorString(err));
            CloseServiceHandle(hSvc);
            CloseServiceHandle(hScm);
            return false;
        }
    }
    CloseServiceHandle(hSvc);

    for (int i = 0; i < 30; ++i) {
        SC_HANDLE probe = OpenServiceW(hScm, kServiceName, SERVICE_QUERY_STATUS);
        if (!probe && GetLastError() == ERROR_SERVICE_DOES_NOT_EXIST) {
            break;
        }
        if (probe) CloseServiceHandle(probe);
        Sleep(250);
    }
    CloseServiceHandle(hScm);

    configurePrivateFirewallBestEffort(false);
    g_log.info("Service AirMeshServer removed cleanly.");
    return true;
}

// ============================================================================
// Windows Service Mode (StartServiceCtrlDispatcherW)
// ============================================================================

SERVICE_STATUS_HANDLE g_statusHandle = nullptr;
HANDLE g_stopEvent = nullptr;
std::atomic<DWORD> g_checkPoint{1};
std::wstring g_svcInstallDir;
std::wstring g_svcDataDir;

void reportServiceState(DWORD state, DWORD win32ExitCode = NO_ERROR, DWORD serviceExitCode = 0, DWORD waitHintMs = 0) {
    if (!g_statusHandle) return;
    SERVICE_STATUS ss{};
    ss.dwServiceType = SERVICE_WIN32_OWN_PROCESS;
    ss.dwCurrentState = state;
    if (state == SERVICE_RUNNING) {
        ss.dwControlsAccepted = SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN | SERVICE_ACCEPT_PRESHUTDOWN;
    } else {
        ss.dwControlsAccepted = 0;
    }
    if (serviceExitCode != 0) {
        ss.dwWin32ExitCode = ERROR_SERVICE_SPECIFIC_ERROR;
        ss.dwServiceSpecificExitCode = serviceExitCode;
    } else {
        ss.dwWin32ExitCode = win32ExitCode;
        ss.dwServiceSpecificExitCode = 0;
    }
    ss.dwWaitHint = waitHintMs;
    ss.dwCheckPoint = (state == SERVICE_RUNNING || state == SERVICE_STOPPED)
        ? 0
        : g_checkPoint.fetch_add(1);
    SetServiceStatus(g_statusHandle, &ss);
}

DWORD WINAPI serviceCtrlHandler(DWORD control, DWORD, LPVOID, LPVOID) {
    switch (control) {
        case SERVICE_CONTROL_STOP:
        case SERVICE_CONTROL_SHUTDOWN:
        case SERVICE_CONTROL_PRESHUTDOWN:
            g_log.info("Received SCM stop/shutdown signal (control=" + std::to_string(control) + ").");
            reportServiceState(SERVICE_STOP_PENDING, NO_ERROR, 0, 15000);
            if (g_stopEvent) {
                SetEvent(g_stopEvent);
            }
            return NO_ERROR;
        case SERVICE_CONTROL_INTERROGATE:
            return NO_ERROR;
        default:
            return ERROR_CALL_NOT_IMPLEMENTED;
    }
}

std::vector<wchar_t> buildChildEnvironmentBlock(const std::wstring &dataDir) {
    std::map<std::wstring, std::wstring, CiWideLess> envMap;
    LPWCH rawEnv = GetEnvironmentStringsW();
    if (rawEnv) {
        const wchar_t *cur = rawEnv;
        while (*cur != L'\0') {
            const size_t len = std::wcslen(cur);
            const std::wstring entry(cur, len);
            const size_t eqPos = entry.find(L'=', 1);
            if (eqPos != std::wstring::npos) {
                envMap[entry.substr(0, eqPos)] = entry.substr(eqPos + 1);
            }
            cur += len + 1;
        }
        FreeEnvironmentStringsW(rawEnv);
    }

    const std::wstring envFile = (std::filesystem::path(dataDir) / L"server.env").wstring();
    envMap[L"DOTENV_CONFIG_PATH"] = envFile;
    envMap[L"AIRMESH_ENV_FILE"] = envFile;
    envMap[L"AIRMESH_USE_OS_DATA_DIR"] = L"true";
    envMap[L"AIRMESH_DATA_DIR"] = dataDir;
    envMap[L"AIRMESH_SERVICE_STDIN_SHUTDOWN"] = L"1";
    if (envMap.find(L"NODE_ENV") == envMap.end()) {
        envMap[L"NODE_ENV"] = L"production";
    }

    std::vector<wchar_t> block;
    for (const auto &kv : envMap) {
        block.insert(block.end(), kv.first.begin(), kv.first.end());
        block.push_back(L'=');
        block.insert(block.end(), kv.second.begin(), kv.second.end());
        block.push_back(L'\0');
    }
    block.push_back(L'\0');
    return block;
}

void pumpPipeToLogFile(HANDLE hReadPipe, std::wstring logFilePath) {
    char buffer[4096];
    for (;;) {
        DWORD bytesRead = 0;
        const BOOL ok = ReadFile(hReadPipe, buffer, sizeof(buffer), &bytesRead, nullptr);
        if (!ok || bytesRead == 0) {
            break;
        }
        appendRawFileShared(logFilePath, buffer, bytesRead);
    }
    CloseHandle(hReadPipe);
}

VOID WINAPI serviceMain(DWORD, LPWSTR *) {
    g_statusHandle = RegisterServiceCtrlHandlerExW(kServiceName, serviceCtrlHandler, nullptr);
    if (!g_statusHandle) {
        g_log.error("RegisterServiceCtrlHandlerExW failed: " + win32ErrorString(GetLastError()));
        return;
    }

    reportServiceState(SERVICE_START_PENDING, NO_ERROR, 0, 20000);
    g_stopEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!g_stopEvent) {
        g_log.error("CreateEventW failed: " + win32ErrorString(GetLastError()));
        reportServiceState(SERVICE_STOPPED, GetLastError());
        return;
    }

    if (!ensureDataAndProtectedEnv(g_svcDataDir)) {
        g_log.error("ServiceMain could not initialize protected Server data directory.");
        CloseHandle(g_stopEvent);
        g_stopEvent = nullptr;
        reportServiceState(SERVICE_STOPPED, ERROR_INVALID_DATA);
        return;
    }

    const std::wstring nodeExe = (std::filesystem::path(g_svcInstallDir) / L"runtime" / L"node.exe").wstring();
    const std::wstring serverJs = (std::filesystem::path(g_svcInstallDir) / L"server" / L"src" / L"server.js").wstring();
    const std::wstring workDir = (std::filesystem::path(g_svcInstallDir) / L"server").wstring();
    const std::wstring outLog = (std::filesystem::path(g_svcDataDir) / L"service-logs" / L"AirMeshServer.out.log").wstring();
    const std::wstring errLog = (std::filesystem::path(g_svcDataDir) / L"service-logs" / L"AirMeshServer.err.log").wstring();

    SECURITY_ATTRIBUTES sa{};
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;

    HANDLE stdinRead = nullptr, stdinWrite = nullptr;
    HANDLE stdoutRead = nullptr, stdoutWrite = nullptr;
    HANDLE stderrRead = nullptr, stderrWrite = nullptr;

    if (!CreatePipe(&stdinRead, &stdinWrite, &sa, 0) ||
        !CreatePipe(&stdoutRead, &stdoutWrite, &sa, 0) ||
        !CreatePipe(&stderrRead, &stderrWrite, &sa, 0)) {
        const DWORD err = GetLastError();
        g_log.error("CreatePipe failed: " + win32ErrorString(err));
        if (stdinRead) CloseHandle(stdinRead);
        if (stdinWrite) CloseHandle(stdinWrite);
        if (stdoutRead) CloseHandle(stdoutRead);
        if (stdoutWrite) CloseHandle(stdoutWrite);
        if (stderrRead) CloseHandle(stderrRead);
        if (stderrWrite) CloseHandle(stderrWrite);
        CloseHandle(g_stopEvent);
        g_stopEvent = nullptr;
        reportServiceState(SERVICE_STOPPED, err);
        return;
    }

    // Ensure parent-owned ends of pipes are NOT inherited by node.exe.
    SetHandleInformation(stdinWrite, HANDLE_FLAG_INHERIT, 0);
    SetHandleInformation(stdoutRead, HANDLE_FLAG_INHERIT, 0);
    SetHandleInformation(stderrRead, HANDLE_FLAG_INHERIT, 0);

    HANDLE hJob = CreateJobObjectW(nullptr, nullptr);
    if (hJob) {
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli{};
        jeli.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        SetInformationJobObject(hJob, JobObjectExtendedLimitInformation, &jeli, sizeof(jeli));
    }

    std::vector<wchar_t> envBlock = buildChildEnvironmentBlock(g_svcDataDir);
    std::wstring cmdLine = L"\"" + nodeExe + L"\" \"" + serverJs + L"\"";

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput = stdinRead;
    si.hStdOutput = stdoutWrite;
    si.hStdError = stderrWrite;

    PROCESS_INFORMATION pi{};
    g_log.info("Spawning AirMesh Server child process: " + wideToUtf8(cmdLine));
    const BOOL created = CreateProcessW(
        nodeExe.c_str(),
        &cmdLine[0],
        nullptr,
        nullptr,
        TRUE,
        CREATE_UNICODE_ENVIRONMENT | CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP | CREATE_SUSPENDED,
        envBlock.data(),
        workDir.c_str(),
        &si,
        &pi
    );
    const DWORD createErr = GetLastError();

    // Child-side handles are no longer needed in the parent wrapper.
    CloseHandle(stdinRead);
    CloseHandle(stdoutWrite);
    CloseHandle(stderrWrite);

    if (!created) {
        g_log.error("CreateProcessW(node.exe) failed: " + win32ErrorString(createErr));
        CloseHandle(stdinWrite);
        CloseHandle(stdoutRead);
        CloseHandle(stderrRead);
        if (hJob) CloseHandle(hJob);
        CloseHandle(g_stopEvent);
        g_stopEvent = nullptr;
        reportServiceState(SERVICE_STOPPED, createErr);
        return;
    }

    if (hJob && !AssignProcessToJobObject(hJob, pi.hProcess)) {
        g_log.warn("AssignProcessToJobObject returned: " + win32ErrorString(GetLastError()));
    }
    ResumeThread(pi.hThread);
    CloseHandle(pi.hThread);

    std::thread outPump(pumpPipeToLogFile, stdoutRead, outLog);
    std::thread errPump(pumpPipeToLogFile, stderrRead, errLog);

    g_log.info("Started node.exe pid=" + std::to_string(pi.dwProcessId) + "; reporting SERVICE_RUNNING.");
    reportServiceState(SERVICE_RUNNING);

    HANDLE waitHandles[2] = {g_stopEvent, pi.hProcess};
    const DWORD waitRes = WaitForMultipleObjects(2, waitHandles, FALSE, INFINITE);

    DWORD finalServiceExit = 0;
    if (waitRes == WAIT_OBJECT_0) {
        // Graceful stop requested by SCM: close stdin pipe to signal SERVICE_STOP to src/server.js.
        reportServiceState(SERVICE_STOP_PENDING, NO_ERROR, 0, 15000);
        CloseHandle(stdinWrite);
        stdinWrite = nullptr;

        for (int i = 0; i < 40; ++i) {
            if (WaitForSingleObject(pi.hProcess, 250) == WAIT_OBJECT_0) {
                break;
            }
            reportServiceState(SERVICE_STOP_PENDING, NO_ERROR, 0, 15000);
        }
        if (WaitForSingleObject(pi.hProcess, 0) != WAIT_OBJECT_0) {
            g_log.warn("Graceful node.exe shutdown exceeded 10s; terminating child process.");
            TerminateProcess(pi.hProcess, 0);
            WaitForSingleObject(pi.hProcess, 5000);
        }
        g_log.info("AirMesh Server stopped cleanly.");
    } else {
        DWORD childExit = 1;
        GetExitCodeProcess(pi.hProcess, &childExit);
        if (stdinWrite) {
            CloseHandle(stdinWrite);
            stdinWrite = nullptr;
        }
        if (childExit == 0) {
            g_log.info("node.exe exited cleanly with code 0 (requested shutdown).");
        } else {
            g_log.error("node.exe exited unexpectedly with code " + std::to_string(childExit) + ".");
            finalServiceExit = childExit;
        }
    }

    if (outPump.joinable()) outPump.join();
    if (errPump.joinable()) errPump.join();

    CloseHandle(pi.hProcess);
    if (hJob) CloseHandle(hJob);
    CloseHandle(g_stopEvent);
    g_stopEvent = nullptr;

    if (finalServiceExit != 0) {
        reportServiceState(SERVICE_STOPPED, ERROR_SERVICE_SPECIFIC_ERROR, finalServiceExit);
    } else {
        reportServiceState(SERVICE_STOPPED, NO_ERROR);
    }
}

} // namespace

int main() {
    int argc = 0;
    LPWSTR *argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv) {
        return 1;
    }

    const std::wstring exePath = getModulePath();
    std::wstring installDir = normalizeDirPath(std::filesystem::path(exePath).parent_path().wstring());
    const std::wstring configuredDataDir = getEnvVarWide(L"AIRMESH_DATA_DIR", L"");
    std::wstring dataDir = normalizeDirPath(
        !configuredDataDir.empty()
            ? configuredDataDir
            : (getEnvVarWide(L"ProgramData", L"C:\\ProgramData") + L"\\AirMeshServer")
    );

    std::wstring action;
    bool serviceFlag = false;

    for (int i = 1; i < argc; ++i) {
        const std::wstring arg = argv[i];
        if (arg == L"--service") {
            serviceFlag = true;
        } else if ((arg == L"--install-dir" || arg == L"-InstallDir") && i + 1 < argc) {
            installDir = normalizeDirPath(argv[++i]);
        } else if ((arg == L"--data-dir" || arg == L"-DataDir") && i + 1 < argc) {
            dataDir = normalizeDirPath(argv[++i]);
        } else if (!arg.empty() && arg[0] != L'-' && action.empty()) {
            action = arg;
            std::transform(action.begin(), action.end(), action.begin(), [](wchar_t c) {
                return static_cast<wchar_t>(std::towlower(c));
            });
        }
    }
    LocalFree(argv);

    const std::wstring wrapperLog = (std::filesystem::path(dataDir) / L"service-logs" / L"AirMeshServer.wrapper.log").wstring();
    const std::wstring installerLog = (std::filesystem::path(dataDir) / L"logs" / L"installer-service.log").wstring();

    if (serviceFlag || action.empty()) {
        g_svcInstallDir = installDir;
        g_svcDataDir = dataDir;
        g_log.configure(wrapperLog, L"", false);

        wchar_t svcNameBuf[] = L"AirMeshServer";
        SERVICE_TABLE_ENTRYW dispatchTable[] = {
            {svcNameBuf, serviceMain},
            {nullptr, nullptr}
        };
        if (!StartServiceCtrlDispatcherW(dispatchTable)) {
            const DWORD err = GetLastError();
            if (err == ERROR_FAILED_SERVICE_CONTROLLER_CONNECT && !serviceFlag) {
                std::fprintf(
                    stdout,
                    "AirMesh Server Windows Service Host\n"
                    "Usage: AirMeshServer.exe <install|uninstall|start|stop|restart|status> [--install-dir <dir>] [--data-dir <dir>]\n"
                );
                return 0;
            }
            g_log.error("StartServiceCtrlDispatcherW failed: " + win32ErrorString(err));
            return static_cast<int>(err);
        }
        return 0;
    }

    if (action == L"status") {
        SERVICE_STATUS_PROCESS ssp{};
        bool exists = false;
        if (!queryScmServiceStatus(&ssp, &exists) || !exists) {
            std::fprintf(stdout, "not-installed\n");
            return 0;
        }
        if (ssp.dwCurrentState == SERVICE_RUNNING) {
            std::fprintf(stdout, "running\n");
        } else if (ssp.dwCurrentState == SERVICE_STOPPED) {
            std::fprintf(stdout, "stopped\n");
        } else {
            std::fprintf(stdout, "transitioning\n");
        }
        return 0;
    }

    g_log.configure(wrapperLog, installerLog, true);

    if (action == L"install") {
        return installOrUpdateService(exePath, installDir, dataDir) ? 0 : 1;
    }
    if (action == L"uninstall") {
        return uninstallService(installDir, dataDir) ? 0 : 1;
    }
    if (action == L"start") {
        SERVICE_STATUS_PROCESS ssp{};
        bool exists = false;
        queryScmServiceStatus(&ssp, &exists);
        if (!exists) {
            return installOrUpdateService(exePath, installDir, dataDir) ? 0 : 1;
        }
        if (!ensureDataAndProtectedEnv(dataDir)) {
            return 1;
        }
        if (startServiceAndWaitReady(dataDir, 20000)) {
            return 0;
        }
        g_log.warn("Direct service start failed; repairing SCM service registration in-place and retrying...");
        return installOrUpdateService(exePath, installDir, dataDir) ? 0 : 1;
    }
    if (action == L"stop") {
        return stopServiceAndWait(installDir, 30000) ? 0 : 1;
    }
    if (action == L"restart") {
        stopServiceAndWait(installDir, 30000);
        SERVICE_STATUS_PROCESS ssp{};
        bool exists = false;
        queryScmServiceStatus(&ssp, &exists);
        if (!exists) {
            return installOrUpdateService(exePath, installDir, dataDir) ? 0 : 1;
        }
        if (!ensureDataAndProtectedEnv(dataDir)) {
            return 1;
        }
        if (startServiceAndWaitReady(dataDir, 20000)) {
            return 0;
        }
        g_log.warn("Service restart failed; repairing SCM service registration in-place and retrying...");
        return installOrUpdateService(exePath, installDir, dataDir) ? 0 : 1;
    }

    g_log.error("Unknown AirMeshServer.exe command: " + wideToUtf8(action));
    return 1;
}
