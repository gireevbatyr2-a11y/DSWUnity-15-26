// Ghidra headless post-script.
// Labels il2cpp functions from script.json and decompiles the ones whose
// (real) name matches one of the SYMBOLS regexes.
//   SYMBOLS  comma separated regexes
//   OUT_DIR  output directory
import ghidra.app.script.GhidraScript;
import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileResults;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionManager;

import java.io.File;
import java.io.FileWriter;
import java.io.PrintWriter;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public class Export extends GhidraScript {
    @Override
    public void run() throws Exception {
        String symbols = System.getenv("SYMBOLS");
        String outDir = System.getenv("OUT_DIR");
        if (outDir == null) outDir = "ghidra-out";
        new File(outDir).mkdirs();

        List<Pattern> patterns = new ArrayList<>();
        if (symbols != null) {
            for (String part : symbols.split(",")) {
                if (!part.trim().isEmpty())
                    patterns.add(Pattern.compile(part.trim(), Pattern.CASE_INSENSITIVE));
            }
        }

        Map<Long, String> names = new HashMap<>();
        File scriptJson = new File("tools/ghidra/script.json");
        if (scriptJson.exists()) {
            String text = new String(Files.readAllBytes(scriptJson.toPath()));
            Matcher m = Pattern.compile(
                "\"Address\"\\s*:\\s*(\\d+)[^}]*?\"Name\"\\s*:\\s*\"([^\"]+)\""
            ).matcher(text);
            while (m.find()) names.put(Long.parseLong(m.group(1)), m.group(2));
        }

        DecompInterface decompiler = new DecompInterface();
        decompiler.openProgram(currentProgram);

        PrintWriter index = new PrintWriter(new FileWriter(outDir + "/index.txt"));
        FunctionManager fm = currentProgram.getFunctionManager();
        int hits = 0;
        for (Function f : fm.getFunctions(true)) {
            String name = names.getOrDefault(f.getEntryPoint().getOffset(), f.getName());
            boolean match = false;
            for (Pattern p : patterns) {
                if (p.matcher(name).find()) { match = true; break; }
            }
            if (!match) continue;
            hits++;
            index.println(f.getEntryPoint() + " " + name);
            DecompileResults res = decompiler.decompileFunction(f, 60, monitor);
            if (res == null || !res.decompileCompleted()) continue;
            String safe = name.replaceAll("[^A-Za-z0-9_.-]", "_");
            PrintWriter w = new PrintWriter(
                new FileWriter(outDir + "/" + f.getEntryPoint() + "_" + safe + ".c"));
            w.println("// " + name + " @ " + f.getEntryPoint());
            w.println(res.getDecompiledFunction().getC());
            w.close();
        }
        index.close();
        println("Export: " + hits + " functions");
    }
}
