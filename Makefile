.PHONY: sim vcd mutation golden clean

sim:
	python3 scripts/run_sim.py

vcd:
	python3 scripts/run_sim.py --vcd

mutation:
	python3 scripts/run_sim.py --mutation-check

# regenerate the golden vectors (needs: pip install encdec8b10b)
golden:
	python3 scripts/gen_golden.py vectors/golden.mem

clean:
	rm -f sim/*.vvp sim/*.vcd
