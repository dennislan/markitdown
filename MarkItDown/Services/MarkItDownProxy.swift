import Foundation
import PDFKit
import Vision

actor MarkItDownProxy {
    private let pythonURL: URL
    private let sitePackagesPath: String
    private let pptConverterPath: String?

    init() {
        let runtime = Self.resolveRuntime()
        self.pythonURL = runtime?.pythonURL ?? URL(fileURLWithPath: "/usr/bin/false")
        self.sitePackagesPath = runtime?.sitePackagesPath ?? ""
        self.pptConverterPath = runtime?.pptConverterSource?.path
    }

    // MARK: - Runtime resolution (embedded bundle first, repo venv as dev fallback)

    private struct PythonRuntime {
        let pythonURL: URL
        let sitePackagesPath: String
        /// Absolute path to PptConverter.py, when available.
        let pptConverterSource: URL?
    }

    /// Locates the Python runtime in priority order:
    /// 1. App-bundle embedded runtime (produced by the "Embed Python Runtime"
    ///    Xcode build phase and build_release.sh).
    /// 2. Repo-local `markitdown-env` during development, derived from this
    ///    source file's own path — no machine-specific absolute paths.
    private static func resolveRuntime() -> PythonRuntime? {
        let fm = FileManager.default

        let resourcesURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/python")
        let bundledVenv = resourcesURL.appendingPathComponent("markitdown-env")
        if fm.fileExists(atPath: bundledVenv.path) {
            return makeRuntime(venvDir: bundledVenv, pptConverterDir: resourcesURL)
        }

        let sourceFile = URL(fileURLWithPath: #filePath) // …/MarkItDown/Services/MarkItDownProxy.swift
        let repoRoot = sourceFile
            .deletingLastPathComponent() // Services
            .deletingLastPathComponent() // MarkItDown
            .deletingLastPathComponent() // repo root
        let devVenv = repoRoot.appendingPathComponent("markitdown-env")
        if fm.fileExists(atPath: devVenv.path) {
            let pptDir = repoRoot.appendingPathComponent("MarkItDown/Resources")
            return makeRuntime(venvDir: devVenv, pptConverterDir: pptDir)
        }

        return nil
    }

    private static func makeRuntime(venvDir: URL, pptConverterDir: URL?) -> PythonRuntime {
        let version = pythonVersion(venvDir: venvDir)
        let pythonURL = venvDir.appendingPathComponent("bin/python3")
        let sitePackagesPath = venvDir
            .appendingPathComponent("lib/python\(version)/site-packages")
            .path
        let pptSource: URL?
        if let dir = pptConverterDir {
            // Converter is copied next to the venv (Contents/Resources/python/)
            // by embed-python.sh; the Xcode Resources phase puts it one level
            // up (Contents/Resources/). Check both so either build layout works.
            let candidates = [dir, dir.deletingLastPathComponent()]
            pptSource = Self.firstExistingFile(named: "PptConverter.py", in: candidates)
        } else {
            pptSource = nil
        }
        return PythonRuntime(
            pythonURL: pythonURL,
            sitePackagesPath: sitePackagesPath,
            pptConverterSource: pptSource
        )
    }

    private static func firstExistingFile(named name: String, in dirs: [URL]) -> URL? {
        for dir in dirs {
            let candidate = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    /// Reads `version = x.y` from the venv's pyvenv.cfg; falls back to "3.14".
    private static func pythonVersion(venvDir: URL) -> String {
        guard let content = try? String(contentsOf: venvDir.appendingPathComponent("pyvenv.cfg"), encoding: .utf8) else {
            return "3.14"
        }
        for line in content.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "version" {
                return parts[1]
            }
        }
        return "3.14"
    }

    // MARK: - Public async entry points (capture actor state, dispatch to nonisolated workers)

    func convertFileWithOptions(
        _ filePath: String,
        enableLLM: Bool,
        llmBaseUrl: String,
        llmApiKey: String?,
        llmModel: String,
        enableOCR: Bool,
        enableAzure: Bool,
        azureEndpoint: String?,
        azureApiKey: String?,
        customPrompt: String,
        imageOutputDirectory: String? = nil,
        imageFilePrefix: String = ""
    ) async throws -> String {
        let pyURL = pythonURL
        let spPath = sitePackagesPath
        let pptPath = pptConverterPath
        let imgDir = imageOutputDirectory
        let imgPrefix = imageFilePrefix
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try self._runConvertWithOptions(
                        filePath: filePath,
                        enableLLM: enableLLM,
                        llmBaseUrl: llmBaseUrl,
                        llmApiKey: llmApiKey,
                        llmModel: llmModel,
                        enableOCR: enableOCR,
                        enableAzure: enableAzure,
                        azureEndpoint: azureEndpoint,
                        azureApiKey: azureApiKey,
                        customPrompt: customPrompt,
                        imageOutputDirectory: imgDir,
                        imageFilePrefix: imgPrefix,
                        pythonURL: pyURL,
                        sitePackagesPath: spPath,
                        pptConverterPath: pptPath
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func convertFile(_ filePath: String, enableOCR: Bool = false, imageOutputDirectory: String? = nil, imageFilePrefix: String = "") async throws -> String {
        let pyURL = pythonURL
        let spPath = sitePackagesPath
        let pptPath = pptConverterPath
        let imgDir = imageOutputDirectory
        let imgPrefix = imageFilePrefix
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try self._runConvert(filePath: filePath, enableOCR: enableOCR, imageOutputDirectory: imgDir, imageFilePrefix: imgPrefix, pythonURL: pyURL, sitePackagesPath: spPath, pptConverterPath: pptPath)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Nonisolated private conversion implementations

    private nonisolated func _runConvert(
        filePath: String,
        enableOCR: Bool,
        imageOutputDirectory: String?,
        imageFilePrefix: String,
        pythonURL: URL,
        sitePackagesPath: String,
        pptConverterPath: String?
    ) throws -> String {
        // Legacy .doc files are not supported by markitdown — fall back to macOS textutil.
        if filePath.lowercased().hasSuffix(".doc") {
            return try _convertWithTextutil(filePath: filePath)
        }

        // Legacy .ppt files need a custom converter. .pdf files go through the
        // default markitdown path; garbled-text detection + OCR fallback now
        // live in Swift (postProcessPDFResult).
        let isPpt = filePath.lowercased().hasSuffix(".ppt")
        if isPpt {
            return try _runConvertWithConverter(
                filePath: filePath,
                converterModule: "PptConverter",
                converterSourcePath: pptConverterPath,
                envKey: "MARKITDOWN_PPT_CONVERTER_PATH",
                enableLLM: false,
                llmBaseUrl: "",
                llmApiKey: nil,
                llmModel: "",
                enableAzure: false,
                azureEndpoint: nil,
                azureApiKey: nil,
                customPrompt: "",
                pythonURL: pythonURL,
                sitePackagesPath: sitePackagesPath,
                imageOutputDirectory: imageOutputDirectory,
                imageFilePrefix: imageFilePrefix
            )
        }

        let escapedPath = filePath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

        var parts = [String]()
        parts.append("import sys, tempfile, os")
        parts.append("sys.path.insert(0, \"\(sitePackagesPath)\")")
        parts.append("from markitdown import MarkItDown")

        parts.append("")
        parts.append("md = MarkItDown(enable_plugins=False)")
        parts.append("result = md.convert(\"\(escapedPath)\", keep_data_uris=True)")
        parts.append("_text = result.text_content")
        parts.append("_images_dir = os.environ.get(\"MARKITDOWN_IMAGES_DIR\")")
        parts.append("_image_prefix = os.environ.get(\"MARKITDOWN_IMAGE_PREFIX\", \"\")")
        parts.append("if _images_dir:")
        parts.append("    os.makedirs(_images_dir, exist_ok=True)")
        parts.append("    import re, base64")
        parts.append("    _counter = {'n': 0}")
        parts.append("    def _extract(_m):")
        parts.append("        _url = _m.group(2)")
        parts.append("        if not _url.startswith('data:image/'):")
        parts.append("            return _m.group(0)")
        parts.append("        _alt = _m.group(1)")
        parts.append("        _ext = _url[11:].split(';', 1)[0].lower()")
        parts.append("        if _ext == 'jpeg':")
        parts.append("            _ext = 'jpg'")
        parts.append("        if _ext == 'svg+xml':")
        parts.append("            _ext = 'svg'")
        parts.append("        if _ext not in ('png', 'jpg', 'gif', 'webp', 'bmp', 'svg', 'ico', 'tiff'):")
        parts.append("            _ext = 'png'")
        parts.append("        _counter['n'] += 1")
        parts.append("        _fname = f\"{_image_prefix}-image-{_counter['n']:03d}.{_ext}\"")
        parts.append("        try:")
        parts.append("            _data = base64.b64decode(_url.split(',', 1)[1])")
        parts.append("            with open(os.path.join(_images_dir, _fname), 'wb') as _f:")
        parts.append("                _f.write(_data)")
        parts.append("        except Exception:")
        parts.append("            return _m.group(0)")
        parts.append("        return f\"![{_alt}](images/{_fname})\"")
        parts.append("    _text = re.sub(r'!\\[([^\\]]*)\\]\\((data:[^)]+)\\)', _extract, _text)")
        parts.append("sys.stdout.write(_text)")

        let script = parts.joined(separator: "\n")
        var imagesEnv: [String: String] = [:]
        if let imageOutputDirectory {
            imagesEnv = ["MARKITDOWN_IMAGES_DIR": imageOutputDirectory, "MARKITDOWN_IMAGE_PREFIX": imageFilePrefix]
        }
        var output: String
        if filePath.lowercased().hasSuffix(".pdf"), let imageOutputDirectory {
            do {
                output = try _convertPDFWithImages(
                    filePath: filePath,
                    imageOutputDirectory: imageOutputDirectory,
                    imageFilePrefix: imageFilePrefix,
                    pythonURL: pythonURL,
                    sitePackagesPath: sitePackagesPath
                )
            } catch {
                output = try _runPython(script: script, filePath: filePath, pythonURL: pythonURL, environment: imagesEnv)
            }
        } else {
            output = try _runPython(script: script, filePath: filePath, pythonURL: pythonURL, environment: imagesEnv)
        }
        if filePath.lowercased().hasSuffix(".pdf") {
            return try postProcessPDFResult(output, filePath: filePath, enableOCR: enableOCR)
        }
        return output
    }

    private nonisolated func _runConvertWithLLM(
        filePath: String,
        apiKey: String,
        model: String,
        pythonURL: URL,
        sitePackagesPath: String,
        pptConverterPath: String?
    ) throws -> String {
        // Legacy .doc files are not supported by markitdown — fall back to macOS textutil.
        if filePath.lowercased().hasSuffix(".doc") {
            return try _convertWithTextutil(filePath: filePath)
        }

        // Legacy .ppt files need a custom converter. .pdf files go through the
        // default markitdown path; garbled-text detection + OCR fallback now
        // live in Swift (postProcessPDFResult).
        let isPpt = filePath.lowercased().hasSuffix(".ppt")
        if isPpt {
            return try _runConvertWithConverter(
                filePath: filePath,
                converterModule: "PptConverter",
                converterSourcePath: pptConverterPath,
                envKey: "MARKITDOWN_PPT_CONVERTER_PATH",
                enableLLM: true,
                llmBaseUrl: "",
                llmApiKey: apiKey,
                llmModel: model,
                enableAzure: false,
                azureEndpoint: nil,
                azureApiKey: nil,
                customPrompt: "",
                pythonURL: pythonURL,
                sitePackagesPath: sitePackagesPath
            )
        }

        let escapedPath = filePath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

        var parts = [String]()
        parts.append("import sys, os")
        parts.append("sys.path.insert(0, \"\(sitePackagesPath)\")")
        parts.append("from markitdown import MarkItDown")

        var kwargs = [String]()
        if !apiKey.isEmpty {
            let escapedKey = apiKey.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let escapedModel = model.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            kwargs.append("llm_client=__llm_client")
            kwargs.append("llm_model=\"\(escapedModel)\"")
            parts.append("from openai import OpenAI")
            parts.append("__llm_client = OpenAI(api_key=\"\(escapedKey)\")")
        }

        if kwargs.isEmpty {
            parts.append("md = MarkItDown(enable_plugins=False)")
        } else {
            let kwargStr = kwargs.joined(separator: ", ")
            parts.append("md = MarkItDown(\(kwargStr))")
        }

        parts.append("result = md.convert(\"\(escapedPath)\", keep_data_uris=True)")
        parts.append("sys.stdout.write(result.text_content)")

        let script = parts.joined(separator: "\n")
        let output = try _runPython(script: script, filePath: filePath, pythonURL: pythonURL)
        if filePath.lowercased().hasSuffix(".pdf") {
            return try postProcessPDFResult(output, filePath: filePath, enableOCR: false)
        }
        return output
    }

    private nonisolated func _runConvertWithOptions(
        filePath: String,
        enableLLM: Bool,
        llmBaseUrl: String,
        llmApiKey: String?,
        llmModel: String,
        enableOCR: Bool,
        enableAzure: Bool,
        azureEndpoint: String?,
        azureApiKey: String?,
        customPrompt: String,
        imageOutputDirectory: String?,
        imageFilePrefix: String,
        pythonURL: URL,
        sitePackagesPath: String,
        pptConverterPath: String?
    ) throws -> String {
        // Legacy .doc files are not supported by markitdown — fall back to macOS textutil.
        if filePath.lowercased().hasSuffix(".doc") {
            return try _convertWithTextutil(filePath: filePath)
        }

        // Legacy .ppt files need a custom converter. .pdf files go through the
        // default markitdown path; garbled-text detection + OCR fallback now
        // live in Swift (postProcessPDFResult).
        let isPpt = filePath.lowercased().hasSuffix(".ppt")
        if isPpt {
            return try _runConvertWithConverter(
                filePath: filePath,
                converterModule: "PptConverter",
                converterSourcePath: pptConverterPath,
                envKey: "MARKITDOWN_PPT_CONVERTER_PATH",
                enableLLM: enableLLM,
                llmBaseUrl: llmBaseUrl,
                llmApiKey: llmApiKey,
                llmModel: llmModel,
                enableAzure: enableAzure,
                azureEndpoint: azureEndpoint,
                azureApiKey: azureApiKey,
                customPrompt: customPrompt,
                pythonURL: pythonURL,
                sitePackagesPath: sitePackagesPath,
                imageOutputDirectory: imageOutputDirectory,
                imageFilePrefix: imageFilePrefix
            )
        }

        let escapedPath = filePath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

        var parts = [String]()
        parts.append("import sys, os")
        parts.append("sys.path.insert(0, \"\(sitePackagesPath)\")")
        parts.append("from markitdown import MarkItDown")

        // Build kwargs list for MarkItDown constructor
        var kwargs = [String]()

        // --- LLM Image Description ---
        if enableLLM, let apiKey = llmApiKey, !apiKey.isEmpty {
            let escapedKey = apiKey.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let escapedModel = llmModel.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

            kwargs.append("llm_client=__llm_client")
            kwargs.append("llm_model=\"\(escapedModel)\"")

            parts.append("from openai import OpenAI")
            if !llmBaseUrl.isEmpty {
                let escapedBase = llmBaseUrl.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                parts.append("__llm_client = OpenAI(api_key=\"\(escapedKey)\", base_url=\"\(escapedBase)\")")
            } else {
                parts.append("__llm_client = OpenAI(api_key=\"\(escapedKey)\")")
            }
        }

        // --- Azure Document Intelligence ---
        if enableAzure, let endpoint = azureEndpoint, !endpoint.isEmpty,
           let azureKey = azureApiKey, !azureKey.isEmpty {
            let escapedEndpoint = endpoint.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let escapedAzureKey = azureKey.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

            kwargs.append("azure_endpoint=\"\(escapedEndpoint)\"")
            kwargs.append("azure_api_key=\"\(escapedAzureKey)\"")

            parts.append("from azure.ai.documentintelligence import DocumentIntelligenceClient")
            parts.append("from azure.core.credentials import AzureKeyCredential")
            parts.append("__azure_client = DocumentIntelligenceClient(")
            parts.append("    endpoint=\"\(escapedEndpoint)\",")
            parts.append("    credential=AzureKeyCredential(\"\(escapedAzureKey)\")")
            parts.append(")")
        }

        // Build the MarkItDown constructor call
        if kwargs.isEmpty {
            parts.append("md = MarkItDown(enable_plugins=False)")
        } else {
            let kwargStr = kwargs.joined(separator: ", ")
            parts.append("md = MarkItDown(\(kwargStr))")
        }

        // --- Execute conversion ---
        if enableLLM && !customPrompt.isEmpty {
            let escapedPrompt = customPrompt.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            parts.append("")
            parts.append("__custom_prompt = \"\(escapedPrompt)\"")
            parts.append("_result = md.convert(\"\(escapedPath)\", keep_data_uris=True)")
            parts.append("_text = _result.text_content")
            parts.append("# Inject custom prompt into image description section")
            parts.append("__marker = '\\n---\\n[Image Description]\\n---\\n'")
            parts.append("if __marker in _text:")
            parts.append("    _text = _text.replace(__marker, __custom_prompt + __marker)")
            parts.append("elif '[LLM image description]' in _text:")
            parts.append("    _text = _text.replace('[LLM image description]', __custom_prompt)")
            parts.append("_result._text_content = _text")
            parts.append("_text = _result.text_content")
            parts.append("_images_dir = os.environ.get(\"MARKITDOWN_IMAGES_DIR\")")
            parts.append("_image_prefix = os.environ.get(\"MARKITDOWN_IMAGE_PREFIX\", \"\")")
            parts.append("if _images_dir:")
            parts.append("    os.makedirs(_images_dir, exist_ok=True)")
            parts.append("    import re, base64")
            parts.append("    _counter = {'n': 0}")
            parts.append("    def _extract(_m):")
            parts.append("        _url = _m.group(2)")
            parts.append("        if not _url.startswith('data:image/'):")
            parts.append("            return _m.group(0)")
            parts.append("        _alt = _m.group(1)")
            parts.append("        _ext = _url[11:].split(';', 1)[0].lower()")
            parts.append("        if _ext == 'jpeg':")
            parts.append("            _ext = 'jpg'")
            parts.append("        if _ext == 'svg+xml':")
            parts.append("            _ext = 'svg'")
            parts.append("        if _ext not in ('png', 'jpg', 'gif', 'webp', 'bmp', 'svg', 'ico', 'tiff'):")
            parts.append("            _ext = 'png'")
            parts.append("        _counter['n'] += 1")
            parts.append("        _fname = f\"{_image_prefix}-image-{_counter['n']:03d}.{_ext}\"")
            parts.append("        try:")
            parts.append("            _data = base64.b64decode(_url.split(',', 1)[1])")
            parts.append("            with open(os.path.join(_images_dir, _fname), 'wb') as _f:")
            parts.append("                _f.write(_data)")
            parts.append("        except Exception:")
            parts.append("            return _m.group(0)")
            parts.append("        return f\"![{_alt}](images/{_fname})\"")
            parts.append("    _text = re.sub(r'!\\[([^\\]]*)\\]\\((data:[^)]+)\\)', _extract, _text)")
            parts.append("sys.stdout.write(_text)")
        } else {
            parts.append("result = md.convert(\"\(escapedPath)\", keep_data_uris=True)")
            parts.append("_text = result.text_content")
            parts.append("_images_dir = os.environ.get(\"MARKITDOWN_IMAGES_DIR\")")
            parts.append("_image_prefix = os.environ.get(\"MARKITDOWN_IMAGE_PREFIX\", \"\")")
            parts.append("if _images_dir:")
            parts.append("    os.makedirs(_images_dir, exist_ok=True)")
            parts.append("    import re, base64")
            parts.append("    _counter = {'n': 0}")
            parts.append("    def _extract(_m):")
            parts.append("        _url = _m.group(2)")
            parts.append("        if not _url.startswith('data:image/'):")
            parts.append("            return _m.group(0)")
            parts.append("        _alt = _m.group(1)")
            parts.append("        _ext = _url[11:].split(';', 1)[0].lower()")
            parts.append("        if _ext == 'jpeg':")
            parts.append("            _ext = 'jpg'")
            parts.append("        if _ext == 'svg+xml':")
            parts.append("            _ext = 'svg'")
            parts.append("        if _ext not in ('png', 'jpg', 'gif', 'webp', 'bmp', 'svg', 'ico', 'tiff'):")
            parts.append("            _ext = 'png'")
            parts.append("        _counter['n'] += 1")
            parts.append("        _fname = f\"{_image_prefix}-image-{_counter['n']:03d}.{_ext}\"")
            parts.append("        try:")
            parts.append("            _data = base64.b64decode(_url.split(',', 1)[1])")
            parts.append("            with open(os.path.join(_images_dir, _fname), 'wb') as _f:")
            parts.append("                _f.write(_data)")
            parts.append("        except Exception:")
            parts.append("            return _m.group(0)")
            parts.append("        return f\"![{_alt}](images/{_fname})\"")
            parts.append("    _text = re.sub(r'!\\[([^\\]]*)\\]\\((data:[^)]+)\\)', _extract, _text)")
            parts.append("sys.stdout.write(_text)")
        }

        let script = parts.joined(separator: "\n")
        var imagesEnv: [String: String] = [:]
        if let imageOutputDirectory {
            imagesEnv = ["MARKITDOWN_IMAGES_DIR": imageOutputDirectory, "MARKITDOWN_IMAGE_PREFIX": imageFilePrefix]
        }
        var output: String
        if filePath.lowercased().hasSuffix(".pdf"), !enableAzure, !enableLLM, let imageOutputDirectory {
            do {
                output = try _convertPDFWithImages(
                    filePath: filePath,
                    imageOutputDirectory: imageOutputDirectory,
                    imageFilePrefix: imageFilePrefix,
                    pythonURL: pythonURL,
                    sitePackagesPath: sitePackagesPath
                )
            } catch {
                output = try _runPython(script: script, filePath: filePath, pythonURL: pythonURL, environment: imagesEnv)
            }
        } else {
            output = try _runPython(script: script, filePath: filePath, pythonURL: pythonURL, environment: imagesEnv)
        }
        if filePath.lowercased().hasSuffix(".pdf") {
            return try postProcessPDFResult(output, filePath: filePath, enableOCR: enableOCR)
        }
        return output
    }

    /// Converts a PDF to Markdown with PyMuPDF (fitz), extracting embedded
    /// images to the images output directory. Falls back to the default
    /// markitdown md.convert script at the call sites on any failure.
    private nonisolated func _convertPDFWithImages(
        filePath: String,
        imageOutputDirectory: String,
        imageFilePrefix: String,
        pythonURL: URL,
        sitePackagesPath: String
    ) throws -> String {
        let escapedPath = filePath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

        var parts = [String]()
        parts.append("import sys, os")
        parts.append("sys.path.insert(0, \"\(sitePackagesPath)\")")
        parts.append("import fitz")
        parts.append("import os")
        parts.append("_images_dir = os.environ.get(\"MARKITDOWN_IMAGES_DIR\")")
        parts.append("_image_prefix = os.environ.get(\"MARKITDOWN_IMAGE_PREFIX\", \"\")")
        parts.append("os.makedirs(_images_dir, exist_ok=True)")
        parts.append("_doc = None")
        parts.append("try:")
        parts.append("    _doc = fitz.open(\"\(escapedPath)\")")
        parts.append("    _out = []")
        parts.append("    _n = 0")
        parts.append("    for _page in _doc:")
        parts.append("        _blocks = _page.get_text(\"dict\")[\"blocks\"]")
        parts.append("        _blocks.sort(key=lambda _b: (_b[\"bbox\"][1], _b[\"bbox\"][0]))")
        parts.append("        for _b in _blocks:")
        parts.append("            if _b[\"type\"] == 0:")
        parts.append("                _lines = []")
        parts.append("                for _l in _b[\"lines\"]:")
        parts.append("                    _text = \"\".join(_s[\"text\"] for _s in _l[\"spans\"]).strip()")
        parts.append("                    if _text:")
        parts.append("                        _lines.append(_text)")
        parts.append("                if _lines:")
        parts.append("                    _out.append(\" \".join(_lines))")
        parts.append("                    _out.append(\"\")")
        parts.append("            elif _b[\"type\"] == 1:")
        parts.append("                try:")
        parts.append("                    _img = _b")
        parts.append("                    _n += 1")
        parts.append("                    _ext = _img[\"ext\"]")
        parts.append("                    if _ext == \"jpeg\":")
        parts.append("                        _ext = \"jpg\"")
        parts.append("                    _fname = f\"{_image_prefix}-image-{_n:03d}.{_ext}\"")
        parts.append("                    with open(os.path.join(_images_dir, _fname), 'wb') as _f:")
        parts.append("                        _f.write(_img[\"image\"])")
        parts.append("                    _out.append(f\"![插图](images/{_fname})\")")
        parts.append("                    _out.append(\"\")")
        parts.append("                except Exception:")
        parts.append("                    pass")
        parts.append("finally:")
        parts.append("    if _doc is not None:")
        parts.append("        _doc.close()")
        parts.append("sys.stdout.write(\"\\n\".join(_out).strip())")

        let script = parts.joined(separator: "\n")
        return try _runPython(
            script: script,
            filePath: filePath,
            pythonURL: pythonURL,
            environment: [
                "MARKITDOWN_IMAGES_DIR": imageOutputDirectory,
                "MARKITDOWN_IMAGE_PREFIX": imageFilePrefix
            ]
        )
    }

    /// Fallback converter for legacy .doc files using macOS textutil.
    private nonisolated func _convertWithTextutil(filePath: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        process.arguments = ["-convert", "txt", "-stdout", filePath]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            throw MarkItDownError.conversionFailed(
                String(localized: "File: \(filePath)") + "\n" +
                String(localized: "Could not launch textutil: \(error.localizedDescription)")
            )
        }

        let outputData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let errorOutput = String(data: errorData, encoding: .utf8) ?? ""

        if process.terminationStatus != 0 {
            throw MarkItDownError.conversionFailed(
                String(localized: "File: \(filePath)") + "\n" +
                String(format: String(localized: "textutil failed (exit code: %d)"), process.terminationStatus) + "\n" +
                (errorOutput.isEmpty ? "" : "stderr:\n\(errorOutput.prefix(500))")
            )
        }

        guard let output = String(data: outputData, encoding: .utf8) else {
            throw MarkItDownError.conversionFailed(
                String(localized: "File: \(filePath)") + "\n" +
                String(localized: "Could not decode textutil output")
            )
        }

        return output
    }

    /// Detects whether markitdown's PDF extraction produced garbled text that
    /// needs an OCR fallback. Mirrors RobustPdfConverter._is_garbled:
    /// (cid:NNN) placeholders, U+FFFD replacement chars, or illegal controls.
    private nonisolated func isGarbledPDFText(_ text: String) -> Bool {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        let cidPattern = #"\(cid:\d+\)"#
        let cidCount = matches(of: cidPattern, in: text)
        if cidCount >= 3 {
            return true
        }
        if text.contains("\u{FFFD}") {
            return true
        }
        let controlPattern = #"[\x{00}-\x{08}\x{0B}\x{0E}-\x{1F}\x{7F}]"#
        return matches(of: controlPattern, in: text) >= 3
    }

    private nonisolated func matches(of pattern: String, in text: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
        let range = NSRange(text.startIndex..., in: text)
        return regex.numberOfMatches(in: text, range: range)
    }

    /// Returns true when `text` is composed solely of Markdown image-reference
    /// lines (the output shape of _convertPDFWithImages for image-only PDFs).
    /// Such scanned/image-only PDFs have no text layer, so the Vision OCR
    /// fallback must still run even though the extraction looks "clean".
    private nonisolated func isOnlyImageReferenceLines(_ text: String) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let pattern = #"^!\[[^\]]*\]\(images/[^)]*\)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let lineString = String(line)
            if lineString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let range = NSRange(lineString.startIndex..., in: lineString)
            if regex.firstMatch(in: lineString, range: range) == nil {
                return false
            }
        }
        return true
    }

    /// Post-processes PDF conversion output. Garbled or empty extractions are
    /// retried via on-device Vision OCR (PDFKit rendering + VNRecognizeTextRequest).
    /// Returns the original output when OCR is unavailable or still fails.
    private nonisolated func postProcessPDFResult(_ text: String, filePath: String, enableOCR: Bool) throws -> String {
        guard enableOCR else { return text }
        guard isGarbledPDFText(text) || isOnlyImageReferenceLines(text) else { return text }
        do {
            let ocrText = try ocrPDFWithVision(filePath: filePath)
            guard !ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return text
            }
            return ocrText
        } catch {
            return text
        }
    }

    /// Renders each PDF page with PDFKit and runs Vision text recognition.
    private nonisolated func ocrPDFWithVision(filePath: String) throws -> String {
        guard let document = PDFDocument(url: URL(fileURLWithPath: filePath)) else {
            throw MarkItDownError.conversionFailed(
                String(localized: "File: \(filePath)") + "\n" +
                String(localized: "Could not open PDF for OCR")
            )
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true

        var pageTexts: [String] = []
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let scale: CGFloat = 2.0
            let targetSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            let pageImage = page.thumbnail(of: targetSize, for: .mediaBox)
            guard let cgImage = pageImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                continue
            }

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])

            guard let observations = request.results else { continue }
            let lines = observations.compactMap { $0.topCandidates(1).first?.string }
            if !lines.isEmpty {
                pageTexts.append(lines.joined(separator: "\n"))
            }
        }

        if pageTexts.isEmpty {
            throw MarkItDownError.conversionFailed(
                String(localized: "File: \(filePath)") + "\n" +
                String(localized: "OCR found no text")
            )
        }
        return pageTexts.joined(separator: "\n\n---\n\n")
    }

    /// Unified conversion for formats that need a custom registered converter
    /// (.ppt → PptConverter) with advanced options.
    private nonisolated func _runConvertWithConverter(
        filePath: String,
        converterModule: String,
        converterSourcePath: String?,
        envKey: String,
        enableLLM: Bool,
        llmBaseUrl: String,
        llmApiKey: String?,
        llmModel: String,
        enableAzure: Bool,
        azureEndpoint: String?,
        azureApiKey: String?,
        customPrompt: String,
        pythonURL: URL,
        sitePackagesPath: String,
        imageOutputDirectory: String? = nil,
        imageFilePrefix: String = ""
    ) throws -> String {
        guard let converterSourcePath else {
            throw MarkItDownError.conversionFailed(
                String(localized: "File: \(filePath)") + "\n" +
                String(localized: "Converter \(converterModule).py not found; cannot convert this file")
            )
        }

        let escapedPath = filePath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")

        var parts = [String]()
        parts.append("import sys, tempfile, os")
        parts.append("sys.path.insert(0, \"\(sitePackagesPath)\")")
        parts.append("from markitdown import MarkItDown")

        parts.append("")
        parts.append("_converter_src = open(os.environ['\(envKey)']).read()")
        parts.append("_converter_path = os.path.join(tempfile.gettempdir(), '\(converterModule).py')")
        parts.append("with open(_converter_path, 'w') as f:")
        parts.append("    f.write(_converter_src)")
        parts.append("sys.path.insert(0, tempfile.gettempdir())")
        parts.append("from \(converterModule) import \(converterModule)")
        parts.append("")
        parts.append("class _RegMarkItDown(MarkItDown):")
        parts.append("    def register_converter(self, converter, *, priority=0.0):")
        parts.append("        from markitdown._markitdown import ConverterRegistration")
        parts.append("        self._converters.insert(0, ConverterRegistration(converter=converter, priority=priority))")

        var kwargs = [String]()

        if enableLLM, let apiKey = llmApiKey, !apiKey.isEmpty {
            let escapedKey = apiKey.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let escapedModel = llmModel.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            kwargs.append("llm_client=__llm_client")
            kwargs.append("llm_model=\"\(escapedModel)\"")
            parts.append("from openai import OpenAI")
            if !llmBaseUrl.isEmpty {
                let escapedBase = llmBaseUrl.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                parts.append("__llm_client = OpenAI(api_key=\"\(escapedKey)\", base_url=\"\(escapedBase)\")")
            } else {
                parts.append("__llm_client = OpenAI(api_key=\"\(escapedKey)\")")
            }
        }

        if enableAzure, let endpoint = azureEndpoint, !endpoint.isEmpty,
           let azureKey = azureApiKey, !azureKey.isEmpty {
            let escapedEndpoint = endpoint.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let escapedAzureKey = azureKey.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            kwargs.append("azure_endpoint=\"\(escapedEndpoint)\"")
            kwargs.append("azure_api_key=\"\(escapedAzureKey)\"")
            parts.append("from azure.ai.documentintelligence import DocumentIntelligenceClient")
            parts.append("from azure.core.credentials import AzureKeyCredential")
            parts.append("__azure_client = DocumentIntelligenceClient(")
            parts.append("    endpoint=\"\(escapedEndpoint)\",")
            parts.append("    credential=AzureKeyCredential(\"\(escapedAzureKey)\")")
            parts.append(")")
        }

        if kwargs.isEmpty {
            parts.append("md = _RegMarkItDown(enable_plugins=False)")
        } else {
            let kwargStr = kwargs.joined(separator: ", ")
            parts.append("md = _RegMarkItDown(\(kwargStr))")
        }
        parts.append("md.register_converter(\(converterModule)())")

        if enableLLM && !customPrompt.isEmpty {
            let escapedPrompt = customPrompt.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            parts.append("")
            parts.append("__custom_prompt = \"\(escapedPrompt)\"")
            parts.append("_result = md.convert(\"\(escapedPath)\", keep_data_uris=True)")
            parts.append("_text = _result.text_content")
            parts.append("__marker = '\\n---\\n[Image Description]\\n---\\n'")
            parts.append("if __marker in _text:")
            parts.append("    _text = _text.replace(__marker, __custom_prompt + __marker)")
            parts.append("elif '[LLM image description]' in _text:")
            parts.append("    _text = _text.replace('[LLM image description]', __custom_prompt)")
            parts.append("_result._text_content = _text")
            parts.append("sys.stdout.write(_result.text_content)")
        } else {
            parts.append("result = md.convert(\"\(escapedPath)\", keep_data_uris=True)")
            parts.append("_text = result.text_content")
            parts.append("_images_dir = os.environ.get(\"MARKITDOWN_IMAGES_DIR\")")
            parts.append("_image_prefix = os.environ.get(\"MARKITDOWN_IMAGE_PREFIX\", \"\")")
            parts.append("if _images_dir:")
            parts.append("    os.makedirs(_images_dir, exist_ok=True)")
            parts.append("    import re, base64")
            parts.append("    _counter = {'n': 0}")
            parts.append("    def _extract(_m):")
            parts.append("        _url = _m.group(2)")
            parts.append("        if not _url.startswith('data:image/'):")
            parts.append("            return _m.group(0)")
            parts.append("        _alt = _m.group(1)")
            parts.append("        _ext = _url[11:].split(';', 1)[0].lower()")
            parts.append("        if _ext == 'jpeg':")
            parts.append("            _ext = 'jpg'")
            parts.append("        if _ext == 'svg+xml':")
            parts.append("            _ext = 'svg'")
            parts.append("        if _ext not in ('png', 'jpg', 'gif', 'webp', 'bmp', 'svg', 'ico', 'tiff'):")
            parts.append("            _ext = 'png'")
            parts.append("        _counter['n'] += 1")
            parts.append("        _fname = f\"{_image_prefix}-image-{_counter['n']:03d}.{_ext}\"")
            parts.append("        try:")
            parts.append("            _data = base64.b64decode(_url.split(',', 1)[1])")
            parts.append("            with open(os.path.join(_images_dir, _fname), 'wb') as _f:")
            parts.append("                _f.write(_data)")
            parts.append("        except Exception:")
            parts.append("            return _m.group(0)")
            parts.append("        return f\"![{_alt}](images/{_fname})\"")
            parts.append("    _text = re.sub(r'!\\[([^\\]]*)\\]\\((data:[^)]+)\\)', _extract, _text)")
            parts.append("sys.stdout.write(_text)")
        }

        let script = parts.joined(separator: "\n")
        var env = [envKey: converterSourcePath]
        if let imageOutputDirectory {
            env["MARKITDOWN_IMAGES_DIR"] = imageOutputDirectory
            env["MARKITDOWN_IMAGE_PREFIX"] = imageFilePrefix
        }
        return try _runPython(
            script: script,
            filePath: filePath,
            pythonURL: pythonURL,
            environment: env
        )
    }

    private nonisolated func _runPython(
        script: String,
        filePath: String,
        pythonURL: URL,
        environment: [String: String] = [:]
    ) throws -> String {
        let process = Process()
        process.executableURL = pythonURL
        process.arguments = ["-c", script]
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            let hint = pythonURL.path.contains("Contents/Resources")
                ? "\n\n" + String(localized: "Please rebuild the app (Product → Build) to ensure the Python runtime is embedded")
                : "\n\n" + String(localized: "Please verify markitdown-env is installed correctly")
            throw MarkItDownError.conversionFailed(
                String(localized: "Could not launch Python process: \(error.localizedDescription)") + "\n" +
                String(localized: "Python path: \(pythonURL.path)") + hint
            )
        }

        // Read stdout/stderr BEFORE waitUntilExit to avoid pipe-buffer deadlock.
        // macOS pipe buffer is ~64KB; if the subprocess writes more than that,
        // it blocks on write() and never exits, so waitUntilExit() would hang
        // forever. Reading first drains the pipe and lets the subprocess finish.
        let outputData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errorData = stderr.fileHandleForReading.readDataToEndOfFile()

        process.waitUntilExit()

        let errorOutput = String(data: errorData, encoding: .utf8) ?? ""

        if process.terminationStatus != 0 {
            let lines = errorOutput.components(separatedBy: "\n").filter { !$0.isEmpty }
            let lastLines = lines.suffix(10).joined(separator: "\n")
            throw MarkItDownError.conversionFailed(
                String(localized: "File: \(filePath)") + "\n" +
                String(format: String(localized: "Exit code: %d"), process.terminationStatus) + "\n" +
                (lastLines.isEmpty ? "" : String(localized: "Python error: \(lastLines)"))
            )
        }

        if !errorOutput.isEmpty, let output = String(data: outputData, encoding: .utf8), output.isEmpty {
            throw MarkItDownError.conversionFailed(
                String(localized: "File: \(filePath)") + "\n" +
                String(localized: "Conversion output was empty") + "\n" +
                "stderr:\n\(errorOutput.prefix(500))"
            )
        }

        guard let output = String(data: outputData, encoding: .utf8) else {
            throw MarkItDownError.conversionFailed(
                String(localized: "File: \(filePath)") + "\n" +
                String(format: String(localized: "Could not decode Python output (stdout size: %d bytes)"), Int32(outputData.count))
            )
        }

        return output
    }
}

enum MarkItDownError: LocalizedError {
    case conversionFailed(String)
    case pythonNotFound
    case invalidInput

    var errorDescription: String? {
        switch self {
        case .conversionFailed(let msg): return msg
        case .pythonNotFound: return String(localized: "Python runtime not found. Verify markitdown-env is installed")
        case .invalidInput: return String(localized: "Invalid input")
        }
    }
}
