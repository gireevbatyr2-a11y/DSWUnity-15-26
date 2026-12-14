// Ghidra headless post-script for a no-analysis import.
// Disassembles, creates and decompiles the functions named by their il2cpp RVA
// (dump.cs "RVA" column), so a 200 MB UnityFramework can be read without a
// multi-hour auto-analysis.
//   RVAS     comma separated hex RVAs (relative to the image base)
//   OUT_DIR  output directory
import ghidra.app.script.GhidraScript;
import ghidra.app.cmd.disassemble.DisassembleCommand;
import ghidra.app.decompiler.DecompInterface;
import ghidra.app.decompiler.DecompileResults;
import ghidra.program.model.address.Address;
import ghidra.program.model.address.AddressSet;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionManager;

import java.io.File;
import java.io.FileWriter;
import java.io.PrintWriter;

public class Targeted extends GhidraScript {
    @Override
    public void run() throws Exception {
        String rvas = System.getenv("RVAS");
        String outDir = System.getenv("OUT_DIR");
        if (outDir == null) outDir = "ghidra-out";
        new File(outDir).mkdirs();
        println("Targeted: imageBase=" + currentProgram.getImageBase());
        if (rvas == null || rvas.trim().isEmpty()) return;

        DecompInterface decompiler = new DecompInterface();
        decompiler.toggleCCode(true);
        decompiler.toggleSyntaxTree(true);
        boolean opened = decompiler.openProgram(currentProgram);
        println("Targeted: decompiler open=" + opened + " msg=" + decompiler.getLastMessage());
        FunctionManager fm = currentProgram.getFunctionManager();
        PrintWriter index = new PrintWriter(new FileWriter(outDir + "/index.txt"));

        for (String part : rvas.split(",")) {
            part = part.trim();
            if (part.isEmpty()) continue;
            long rva = Long.parseLong(part.replace("0x", ""), 16);
            Address addr = currentProgram.getImageBase().add(rva);
            AddressSet window = new AddressSet(addr, addr.add(0x4000));
            DisassembleCommand cmd = new DisassembleCommand(addr, window, true);
            cmd.applyTo(currentProgram, monitor);

            Function f = fm.getFunctionAt(addr);
            if (f == null) {
                try {
                    f = createFunction(addr, null);
                } catch (Exception e) {
                    println("Targeted: createFunction failed at " + addr + ": " + e);
                    continue;
                }
            }
            if (f == null) {
                println("Targeted: no function at " + addr);
                continue;
            }
            println("Targeted: " + addr + " body=" + f.getBody().getNumAddresses());
            index.println(addr + " " + f.getName());
            DecompileResults res = decompiler.decompileFunction(f, 180, monitor);
            if (res == null || res.getDecompiledFunction() == null) {
                // A tail-call or jump-table tail can leave the body short of the
                // real end; re-disassemble the whole function body and retry.
                println("Targeted: retry at " + addr + " :: " +
                        (res == null ? "null" : res.getErrorMessage()));
                new DisassembleCommand(f.getBody(), null, true).applyTo(currentProgram, monitor);
                Function again = fm.getFunctionContaining(addr);
                if (again != null) f = again;
                res = decompiler.decompileFunction(f, 180, monitor);
            }
            if (res == null || res.getDecompiledFunction() == null) {
                println("Targeted: decompile failed at " + addr + " :: " +
                        (res == null ? "null" : res.getErrorMessage()));
                continue;
            }
            if (!res.decompileCompleted()) {
                println("Targeted: partial decompile at " + addr);
            }
            if (res.getErrorMessage() != null && !res.getErrorMessage().isEmpty()) {
                println("Targeted: note at " + addr + " :: " + res.getErrorMessage());
            }
            PrintWriter w = new PrintWriter(new FileWriter(outDir + "/" + part + ".c"));
            w.println("// " + f.getName() + " @ " + addr);
            w.println(res.getDecompiledFunction().getC());
            w.close();
        }
        index.close();
        println("Targeted: done");
    }
}
