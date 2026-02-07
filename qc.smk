# 1. define the list of tools that should run NanoPlot
# These are the tools that use long reads, and thus have long read files available for QC
NanoPlot_tools = ["flye", "metaspades", "nextpolish"]

# --- Helper Function for Dynamic Assembly Input ---
# This function is necessary because different tools (like megahit) use different
# output file names, and Snakemake needs to know which exact file to expect.
def get_assembly_file(wildcards):
    """
    Dynamically determines the path to the assembled FASTA file based on the assembly tool,
    handling tools like MEGAHIT and metaMDBG that use non-standard output names.
    """
    assembly_tool = wildcards.tool
    sample = wildcards.sample
    output_base = config['output_dir']
 
    if assembly_tool == "megahit":
        return f"{output_base}/{sample}/assembly.megahit/final.contigs.fa"
    if assembly_tool == "metamdbg":
        return f"{output_base}/{sample}/assembly.metamdbg/contigs.fasta"
    # Handle all other tools
    return f"{output_base}/{sample}/assembly.{assembly_tool}/assembly.fasta"


# ---
# Step 8: Assembly Statistics (Basic Metrics)
# ---
rule assembly_stats:
    """
    Calculates basic assembly statistics (N50, total length, etc.) using BBMap's stats.sh.
    This rule provides the simple 'assembly_stats.txt' needed by the final 'all' rule.
    """
    input:
        assembly = get_assembly_file
    output:
        stats = "qc/{tool}_{sample}/assembly_stats.txt"
    params:
        outdir = "qc/{tool}_{sample}",
        container_path = QC_CONTAINER
    threads: config["threads"]
    container: QC_CONTAINER
    log: "logs/qc_assembly_stats_{tool}_{sample}.log"
    run:
        # Define necessary variables
        CONTAINER = params.container_path
        LOG = log
        OUTDIR = params.outdir

        # 1. Create Output Directory
        shell(f"mkdir -p {OUTDIR}")

        # 2. Log and Run stats.sh (BBMap)
        shell(f'echo "Calculating assembly stats for {wildcards.tool} on {wildcards.sample}..." >> {LOG}')

        # Run singularity, redirecting stdout to the assembly stats file and stderr to the log
        cmd = f"singularity exec {CONTAINER} stats.sh in={input.assembly} > {output.stats} 2>> {LOG}"
        shell(cmd)

# ---
# Step 9a: Short-Read Dependent QC (Common to All Assemblies)
# ---
rule quast_qc:
    """
    Runs QUAST on the assembly to generate quality metrics and reports.
    """
    input:
        assembly=get_assembly_file
    output:
        report="qc/{tool}_{sample}/quast/report.html"
    params:
        container="containers/qc_tools_miniconda.sif",
        threads=config["threads"]
    log:
        "logs/qc_quast_{tool}_{sample}.log"
    shell:
        "singularity exec {params.container} quast.py {input.assembly} -o qc/{wildcards.tool}_{wildcards.sample}/quast --threads {params.threads} --min-contig 10 2>> {log}"
# ---
# Step 9a: Short-Read Dependent QC (Common to All Assemblies)
# ---
rule bbmap_qc:
    """
    Runs BBMap's bbmap.sh to generate mapping statistics of trimmed short reads to the assembly.
    """
    input:
        assembly=get_assembly_file,
        reads="trimmed_reads/{sample}_interleaved_trimmed.fastq.gz"
    output:
        stats="qc/{tool}_{sample}/bbmap/stats_summary.txt"
    params:
        container="containers/qc_tools_miniconda.sif",
        threads=config["threads"]
    log:
        "logs/qc_bbmap_{tool}_{sample}.log"
    shell:
        "singularity exec {params.container} bbmap.sh ref={input.assembly} in={input.reads} out={output.stats} 2>> {log}"
# ---
# Step 9a: Short-Read Dependent QC (Common to All Assemblies)
# ---
rule fastqc_raw_reads:
    """
    Runs FastQC on the raw short reads to generate quality reports.
    """
    input:
        reads=config["input_reads"]["short_interleaved"]
    output:
        zip="qc/fastqc_raw_reads/{sample}_interleaved_fastqc.zip"
    params:
        container="containers/qc_tools_miniconda.sif"
    log:
        "logs/qc_fastqc_raw_{sample}.log"
    shell:
        "singularity exec {params.container} fastqc {input.reads} -o qc/fastqc_raw_reads 2>> {log}"
# ---
# Step 9a: Short-Read Dependent QC (Common to All Assemblies)
# ---
rule fastqc_trimmed_reads:
    """
    Runs FastQC on the trimmed short reads to generate quality reports.
    """
    input:
        reads="trimmed_reads/{sample}_interleaved_trimmed.fastq.gz"
    output:
        zip="qc/fastqc/{sample}_interleaved_trimmed_fastqc.zip"
    params:
        container="containers/qc_tools_miniconda.sif"
    log:
        "logs/qc_fastqc_{sample}.log"
    shell:
        "singularity exec {params.container} fastqc {input.reads} -o qc/fastqc 2>> {log}"

# ---
# Step 9b: Long-Read Dependent QC (NanoPlot)
# ---
rule nanoplot_qc:
    """
    Runs NanoPlot on the filtered long reads. This rule implicitly runs only for S1,
    as 'LONG_READS_FILTERED' is only defined for that context.
    """
    # Requires sample S1 to be present in the target output
    input:
        long_reads = f"/storage/biology/projects/miller-lowry/beitner/data/{{sample}}_long_reads_filtered.fastq.gz"
    output:
        html = "qc/{tool}_{sample}/nanoplot/NanoPlot-report.html",
    log:
        "logs/qc_nanoplot_{tool}_{sample}.log"
    params:
        threads = config["threads"],
        outdir = "qc/{tool}_{sample}/nanoplot",
        qc_outdir_base = "qc/{tool}_{sample}",
        container_path = NANOPLOT_CONTAINER
    wildcard_constraints:
        tool = "|".join(NanoPlot_tools)
    conda:
        "envs/nanoplot_nanoqc.yaml"
    shell:
        """
        set -euo pipefail;
        LOG="{log}"
        QC_OUTDIR="{params.qc_outdir_base}"
        
        echo "Running NanoPlot for long reads..." >> $LOG
        
        mkdir -p $QC_OUTDIR/nanoplot
    # input.long_reads is a FASTQ (filtered long reads), so pass with --fastq
    NanoPlot -t {params.threads} --outdir $QC_OUTDIR/nanoplot --fastq {input.long_reads} 2>> $LOG
        """


# ---
# Step 9c: Long-Read Dependent QC (NanoQC - S1 Only)
# ---
rule nanoqc_qc:
    """
    Runs NanoQC on the filtered long reads. This rule implicitly runs only for S1.
    """
    # Requires sample S1 to be present in the target output
    input:
        long_reads = "data/S1_long_reads_filtered.fastq.gz",
    output:
        nanoqc_report = "qc/{tool}_S1/nanoqc/nanoQC.html",
    log:
        "logs/qc_nanoqc_{tool}_S1.log"
    params:
        threads = config["threads"],
        qc_outdir_base = "qc/{tool}_S1",
        container_path = QC_CONTAINER
    conda:
        "envs/nanoplot_nanoqc.yaml"
    resources:
        latency_wait=30
    shell:
        """
        set -euo pipefail;
        LOG="{log}"
        QC_OUTDIR="{params.qc_outdir_base}"

        echo "Running NanoQC for long reads..." >> $LOG

        mkdir -p $QC_OUTDIR/nanoqc
        nanoQC -o $QC_OUTDIR/nanoqc {input.long_reads} 2>> $LOG
        """
