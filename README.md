# QoC Measurement
Quality of Cybersecurity PCA analysis R files and Python tools for synthetic data creation.

## Python tools
The python tools require python3.  

To run the tools, you will need to install the requirements:

'''bash
pip install -r requirements.txt
'''

To run the tools"

'''bash
cd python-tools
python3 Synthetic_Data.py \
        --workbook "Industry_Benchmarks.xlsx" \
        --records-per-sector 1000 \
        --output synthetic_data.csv \
        --seed 2026
'''

You will have to manually add the output .csv data into the spreadsheet.

Then you can run:

'''bash
python3 Calculate_Likert.py
'''

## R code

There are two R files.  One will generate the Polychoric PCA analysis and the other will generate the Confirmatory Factor Analysis.

Both of these files will read from the Industry_Benchmarks.xlsx file and use the Likert Mapping sheet that was generated from the python tools above.  They will out put plot diagrams as png files and csv data that was created as part of the analysis.

You may need to change the workbook_path variable in each file to point to where the xlsx resides on your system.



