clc; clear;

% =========================================================================
% Outpatient Data Cleaning, Validation, and Segmented Export Pipeline
% =========================================================================

disp('1. Loading raw outpatient Excel data...');
file_path = 'data_original/analysis_result_2026-04-10_outpatient.xlsx'; 
sheet_name = 'analysis_result_2026-04-10_outp'; 

% Enforce all columns as 'string' to prevent precision issues
opts = detectImportOptions(file_path, 'Sheet', sheet_name);
opts = setvartype(opts, 'string'); 
df = readtable(file_path, opts);

% -------------------------------------------------------------------------
disp('2. Building Global Unique IDs...');
[hospitals, ~, hosp_idx] = unique(df.hospital_name, 'stable');
df.hospital_id = hosp_idx;
df.Global_ID = string(df.hospital_id) + "_" + string(df.patient_code);

% -------------------------------------------------------------------------
disp('3. Cleaning demographics and removing invalid records...');

% Sex Standardization
raw_sex = strtrim(upper(string(df.sex))); 
clean_sex = repmat("", height(df), 1);    
clean_sex(ismember(raw_sex, ["男", "1", "M", "男性"])) = "男";
clean_sex(ismember(raw_sex, ["女", "2", "F", "女性"])) = "女";
df.Clean_Sex = clean_sex;

% Age Cleaning and Month Calculation
raw_age = strtrim(string(df.age));
age_months = NaN(height(df), 1); 

for i = 1:height(df)
    val = raw_age(i);
    if ismissing(val) || val == "", continue; end
    
    % Regex matching for various Chinese age formats
    tok = regexp(val, '^(\d+)\s*岁\s*(\d+)\s*月', 'tokens');
    if ~isempty(tok), age_months(i) = str2double(tok{1}{1}) * 12 + str2double(tok{1}{2}); continue; end
    tok = regexp(val, '^(\d+)\s*岁', 'tokens');
    if ~isempty(tok), age_months(i) = str2double(tok{1}{1}) * 12; continue; end
    tok = regexp(val, '^(\d+)\s*月\s*(\d+)\s*天', 'tokens');
    if ~isempty(tok), age_months(i) = str2double(tok{1}{1}); continue; end
    tok = regexp(val, '^(\d+)\s*月', 'tokens');
    if ~isempty(tok), age_months(i) = str2double(tok{1}{1}); continue; end
    tok = regexp(val, '\d+\s*天', 'match');
    if ~isempty(tok), age_months(i) = 0; continue; end
    
    num_val = str2double(val);
    if ~isnan(num_val) && num_val >= 0 && num_val <= 120 
        age_months(i) = num_val * 12;
    end
end

% Standardize integer years
df.Clean_Age_Years = floor(age_months / 12);

df.Age_Group = repmat("缺失或异常", height(df), 1);
df.Age_Group(age_months <= 60) = "<5岁";
df.Age_Group(age_months > 60 & age_months < 780) = "5-64岁";
df.Age_Group(age_months >= 780) = "≥65岁";

% Remove records with missing or abnormal age data
disp(' -> Removing records with missing or abnormal age...');
valid_age_idx = df.Age_Group ~= "缺失或异常";
df = df(valid_age_idx, :);
fprintf(' -> Done. Remaining outpatient records with valid age: %d.\n', height(df));

% -------------------------------------------------------------------------
disp('4. Parsing dates, calculating duration, and validating timeline logic...');

df.Clean_Visit_Date    = datetime(df.new_visit_date, 'InputFormat', 'yyyy-MM-dd');
df.Clean_Combined_Date = datetime(df.new_date, 'InputFormat', 'yyyy-MM-dd');

try
    df.Clean_Admit_Date  = datetime(df.new_admit_date, 'InputFormat', 'yyyy-MM-dd');
    df.Clean_Discharge   = datetime(df.new_discharge_date, 'InputFormat', 'yyyy-MM-dd');
    df.Clean_ICU_In      = datetime(df.new_icu_in_date, 'InputFormat', 'yyyy-MM-dd');
    df.Clean_ICU_Out     = datetime(df.new_icu_out_date, 'InputFormat', 'yyyy-MM-dd');
    df.Clean_Death_Date  = datetime(df.new_death_date, 'InputFormat', 'yyyy-MM-dd');
catch
    df.Clean_Admit_Date  = datetime(df.new_admit_date);
    df.Clean_Discharge   = datetime(df.new_discharge_date);
    df.Clean_ICU_In      = datetime(df.new_icu_in_date);
    df.Clean_ICU_Out     = datetime(df.new_icu_out_date);
    df.Clean_Death_Date  = datetime(df.new_death_date);
end

% LOS Calculation: set 0 days to 0.5
df.LOS_Days = days(df.Clean_Discharge - df.Clean_Admit_Date);
df.LOS_Days(df.LOS_Days == 0) = 0.5; 
df.LOS_Days(df.LOS_Days < 0) = NaN; 

df.ICU_LOS_Days = days(df.Clean_ICU_Out - df.Clean_ICU_In);
df.ICU_LOS_Days(df.ICU_LOS_Days == 0) = 0.5; 
df.ICU_LOS_Days(df.ICU_LOS_Days < 0) = NaN;

% Flag determination
valid_ip_code = ~ismissing(df.inpatient_code) & ...
                strtrim(df.inpatient_code) ~= "" & ...
                strtrim(upper(df.inpatient_code)) ~= "NAN" & ...
                strtrim(upper(df.inpatient_code)) ~= "NA";

df.Flag_Admitted = (strtrim(df.is_admitted) == "是") | valid_ip_code;
df.Flag_ICU      = (strtrim(df.is_icu) == "是");
df.Flag_Death    = (strtrim(df.is_death) == "是");

% Timeline Logic Cleaning: Flags are set to false if events occurred before the visit date
hist_admit   = df.Clean_Admit_Date < df.Clean_Visit_Date;
hist_disc    = df.Clean_Discharge  < df.Clean_Visit_Date;
hist_icu_in  = df.Clean_ICU_In     < df.Clean_Visit_Date;
hist_icu_out = df.Clean_ICU_Out    < df.Clean_Visit_Date;
hist_death   = df.Clean_Death_Date < df.Clean_Visit_Date;

invalid_idx = hist_admit | hist_disc | hist_icu_in | hist_icu_out | hist_death;

df.Flag_Admitted(invalid_idx) = false;
df.Flag_ICU(invalid_idx)      = false; 
df.Flag_Death(invalid_idx)    = false; 
df.LOS_Days(invalid_idx)      = NaN;
df.ICU_LOS_Days(invalid_idx)  = NaN;
df.Clean_Admit_Date(invalid_idx) = NaT;
df.Clean_Discharge(invalid_idx)  = NaT;
df.Clean_ICU_In(invalid_idx)     = NaT;
df.Clean_ICU_Out(invalid_idx)    = NaT;
df.Clean_Death_Date(invalid_idx) = NaT;
df.inpatient_code(invalid_idx) = "";
df.is_admitted(invalid_idx)    = ""; 
df.is_icu(invalid_idx)         = "";
df.is_death(invalid_idx)       = "";

% -------------------------------------------------------------------------
disp('5. Applying strict timeframe filter (2023.09.01 - 2025.08.31)...');

global_start = datetime('2023-09-01', 'InputFormat', 'yyyy-MM-dd');
global_end   = datetime('2025-08-31', 'InputFormat', 'yyyy-MM-dd');

valid_idx = df.Clean_Combined_Date >= global_start & df.Clean_Combined_Date <= global_end;
df = df(valid_idx, :);

fprintf(' -> Time filter applied. Remaining valid outpatient records: %d.\n', height(df));

% -------------------------------------------------------------------------
disp('6. Statistical grouping and file export...');

periods = struct();
periods(1).name = 'overall_23to25';
periods(1).start_date = datetime('2023-09-01');
periods(1).end_date   = datetime('2025-08-31');

periods(2).name = '2023_2024';
periods(2).start_date = datetime('2023-09-01');
periods(2).end_date   = datetime('2024-08-31');

periods(3).name = '2024_2025';
periods(3).start_date = datetime('2024-09-01');
periods(3).end_date   = datetime('2025-08-31');

age_categories = ["全年龄段(总计)", "<5岁", "5-64岁", "≥65岁"];

valid_counts = zeros(length(periods), 1);

for p = 1:length(periods)
    p_name  = periods(p).name;
    p_start = periods(p).start_date;
    p_end   = periods(p).end_date;
    
    fprintf('\n>>> Processing period: %s (%s to %s)\n', p_name, datestr(p_start,'yyyy-mm-dd'), datestr(p_end,'yyyy-mm-dd'));
    
    curr_idx = df.Clean_Combined_Date >= p_start & df.Clean_Combined_Date <= p_end;
    curr_df = df(curr_idx, :);
    valid_counts(p) = height(curr_df);
    
    if isempty(curr_df), continue; end

    % Initialize summary table
    num_rows = length(hospitals) * length(age_categories);
    Results = table('Size', [num_rows, 18], ...
        'VariableTypes', {'double', 'string', 'string', 'double', 'double', ...
                          'double', 'double', 'double', 'double', 'double', 'double', ...
                          'datetime', 'datetime', ...
                          'double', 'double', 'double', 'double', 'double'}, ...
        'VariableNames', {'Hospital_ID', 'Hospital_Name', 'Age_Group', 'Visits_Count', 'Distinct_Patients', ...
                          'Admitted_Entries', 'Admitted_Distinct_Patients', ...
                          'ICU_Entries', 'ICU_Distinct_Patients', 'Death_Entries', 'Death_Distinct_Patients', ...
                          'First_Visit_Date', 'Last_Visit_Date', ...
                          'Median_LOS_Days', 'LOS_Valid_Sample', ...
                          'Median_ICU_LOS_Days', 'ICU_LOS_Valid_Sample','Reporting_Duration_Days'});

    Results.Median_LOS_Days(:) = NaN;
    Results.LOS_Valid_Sample(:) = NaN;
    Results.Median_ICU_LOS_Days(:) = NaN;
    Results.ICU_LOS_Valid_Sample(:) = NaN;

    row_idx = 1;
    for i = 1:length(hospitals)
        sub_hosp = curr_df(curr_df.hospital_id == i, :);
        for j = 1:length(age_categories)
            age_cat = age_categories(j);
            sub_data = sub_hosp;
            if age_cat ~= "全年龄段(总计)"
                sub_data = sub_hosp(sub_hosp.Age_Group == age_cat, :);
            end
            
            Results.Hospital_ID(row_idx) = i;
            Results.Hospital_Name(row_idx) = hospitals(i);
            Results.Age_Group(row_idx) = age_cat;
            
            if isempty(sub_data), row_idx = row_idx + 1; continue; end
            
            Results.Visits_Count(row_idx) = height(sub_data);
            Results.Distinct_Patients(row_idx) = length(unique(sub_data.Global_ID));
            
            admit_data = sub_data(sub_data.Flag_Admitted, :);
            Results.Admitted_Entries(row_idx) = height(admit_data);
            Results.Admitted_Distinct_Patients(row_idx) = length(unique(admit_data.Global_ID));
            
            icu_data = sub_data(sub_data.Flag_ICU, :);
            Results.ICU_Entries(row_idx) = height(icu_data);
            Results.ICU_Distinct_Patients(row_idx) = length(unique(icu_data.Global_ID));
            
            death_data = sub_data(sub_data.Flag_Death, :);
            Results.Death_Entries(row_idx) = height(death_data);
            Results.Death_Distinct_Patients(row_idx) = length(unique(death_data.Global_ID));
            
            Results.First_Visit_Date(row_idx) = min(sub_data.Clean_Visit_Date, [], 'omitnan');
            Results.Last_Visit_Date(row_idx)  = max(sub_data.Clean_Visit_Date, [], 'omitnan');
            Results.Reporting_Duration_Days(row_idx) = days(Results.Last_Visit_Date(row_idx) - Results.First_Visit_Date(row_idx));
            
            Results.Median_LOS_Days(row_idx)  = median(admit_data.LOS_Days, 'omitnan'); 
            Results.LOS_Valid_Sample(row_idx) = sum(~isnan(admit_data.LOS_Days));
            
            Results.Median_ICU_LOS_Days(row_idx)  = median(icu_data.ICU_LOS_Days, 'omitnan'); 
            Results.ICU_LOS_Valid_Sample(row_idx) = sum(~isnan(icu_data.ICU_LOS_Days));
            
            row_idx = row_idx + 1;
        end
    end

    % --- 6.3 Processing detailed CSV output ---
    export_df = curr_df;
    csv_clean_date = @(d) fillmissing(string(d, 'yyyy-MM-dd'), 'constant', "");
    csv_clean_num  = @(n) strrep(string(n), "NaN", "");

    export_df.Clean_Visit_Date    = csv_clean_date(export_df.Clean_Visit_Date);
    export_df.Clean_Admit_Date    = csv_clean_date(export_df.Clean_Admit_Date);
    export_df.Clean_Discharge     = csv_clean_date(export_df.Clean_Discharge);
    export_df.Clean_Combined_Date = csv_clean_date(export_df.Clean_Combined_Date);
    export_df.Clean_ICU_In        = csv_clean_date(export_df.Clean_ICU_In);
    export_df.Clean_ICU_Out       = csv_clean_date(export_df.Clean_ICU_Out);
    export_df.Clean_Death_Date    = csv_clean_date(export_df.Clean_Death_Date);

    export_df.LOS_Days     = csv_clean_num(export_df.LOS_Days);
    export_df.ICU_LOS_Days = csv_clean_num(export_df.ICU_LOS_Days);
    export_df.age          = csv_clean_num(export_df.Clean_Age_Years); 
    export_df.sex          = export_df.Clean_Sex; 

    % Remove unnecessary internal processing variables
    cols_to_remove = {'Clean_Age_Years', 'Clean_Sex', 'visit_date', 'admit_date', 'discharge_date', ...
                      'icu_in_date', 'icu_out_date', 'death_date', 'batch', ...
                      'process_visit_date', 'new_visit_date', ...
                      'process_admit_date', 'process_discharge_date', 'new_admit_date', ...
                      'new_discharge_date', 'process_icu_in_date', 'process_icu_out_date', ...
                      'new_icu_in_date', 'new_icu_out_date', 'process_death_date', ...
                      'new_death_date', 'process_date', 'new_date', 'Age_Group'};
    actual_remove = intersect(export_df.Properties.VariableNames, cols_to_remove);
    export_df = removevars(export_df, actual_remove);

    % --- 6.4 Formatting summary table ---
    export_Results = Results;
    sum_clean_date = @(d) fillmissing(string(d, 'yyyy-MM-dd'), 'constant', "NA");
    export_Results.First_Visit_Date = sum_clean_date(export_Results.First_Visit_Date);
    export_Results.Last_Visit_Date  = sum_clean_date(export_Results.Last_Visit_Date);

    med_los_cell  = num2cell(export_Results.Median_LOS_Days);
    samp_los_cell = num2cell(export_Results.LOS_Valid_Sample);
    med_icu_cell  = num2cell(export_Results.Median_ICU_LOS_Days);
    samp_icu_cell = num2cell(export_Results.ICU_LOS_Valid_Sample);
    
    med_los_cell(isnan(export_Results.Median_LOS_Days))   = {'NA'};
    samp_los_cell(isnan(export_Results.LOS_Valid_Sample)) = {'NA'};
    med_icu_cell(isnan(export_Results.Median_ICU_LOS_Days)) = {'NA'};
    samp_icu_cell(isnan(export_Results.ICU_LOS_Valid_Sample)) = {'NA'};

    export_Results.Median_LOS_Days = med_los_cell;
    export_Results.LOS_Valid_Sample = samp_los_cell;
    export_Results.Median_ICU_LOS_Days = med_icu_cell;
    export_Results.ICU_LOS_Valid_Sample = samp_icu_cell;

    dur_cell = num2cell(export_Results.Reporting_Duration_Days);
    dur_cell(isnan(export_Results.Reporting_Duration_Days)) = {'NA'};
    export_Results.Reporting_Duration_Days = dur_cell;

    % --- 6.5 File Writing ---
    csv_filename = sprintf('data_processed/a_outpatient_data_%s.csv', p_name);
    excel_filename = sprintf('data/a_outpatient_summary_%s.xlsx', p_name);
    writetable(export_df, csv_filename);
    writetable(export_Results, excel_filename);
    
    fprintf('  => Successfully saved: %s\n', csv_filename);
    fprintf('  => Successfully saved: %s\n', excel_filename);
end

disp('=========================================================================');
disp('Processing complete!');
for p = 1:length(periods)
    fprintf('  [%s] Remaining valid records: %d\n', periods(p).name, valid_counts(p));
end
disp('=========================================================================');
