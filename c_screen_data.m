clc; clear;

% =========================================================================
% Hospital Quality Control (QC) and Geographic Metadata Mapping
%
% Goal: Filter hospitals based on strict research inclusion criteria, 
% link geographic metadata from the master dictionary, and standardize 
% all variables into English for international reporting.
%
% QC Criteria:
% 1. Must have valid hospital bed counts (>0).
% 2. Annualized patients >= 100 (Extrapolated).
% 3. Global reporting duration >= 300 days.
% =========================================================================

disp('1. Loading hospital metadata dictionary (hospital_info.xlsx)...');
h_info_path = 'data_original/hospital_info.xlsx';
df_h_raw = readtable(h_info_path, 'VariableNamingRule', 'preserve');

% Initial Cleanup: Exclude hospitals missing bed counts
df_h_raw = df_h_raw(~(isnan(df_h_raw.hospital_total_beds) | df_h_raw.hospital_total_beds <= 0), :);

disp('2. Establishing global hospital whitelist via QC criteria...');
% Load the overall cross-summary to determine the whitelist
df_overall = readtable('data/b_cross_summary_overall_23to25.xlsx', 'VariableNamingRule', 'preserve');
df_overall.Age_Group = string(df_overall.Age_Group);

% Defensive Type Casting: Ensure numeric types for calculation
if ~isnumeric(df_overall.Annualized_Infected_Patients)
    df_overall.Annualized_Infected_Patients = str2double(string(df_overall.Annualized_Infected_Patients));
end
if ~isnumeric(df_overall.Global_Reporting_Duration_Days)
    df_overall.Global_Reporting_Duration_Days = str2double(string(df_overall.Global_Reporting_Duration_Days));
end

% Filter based on QC thresholds for the "Total" age group
qc_rows = df_overall(df_overall.Age_Group == "全年龄段(总计)", :);
valid_hosp_list = qc_rows.Hospital_Name(qc_rows.Annualized_Infected_Patients >= 100 & ...
                                        qc_rows.Global_Reporting_Duration_Days >= 300);
                                        
% Determine the final 41-hospital whitelist
final_hosp_list = intersect(string(valid_hosp_list), string(df_h_raw.hospital_name));
fprintf('  -> QC Complete: %d hospitals verified for the whitelist.\n', length(final_hosp_list));

period_suffixes = {'overall_23to25', '2023_2024', '2024_2025'};
target_ages_cn = ["全年龄段(总计)", "<5岁", "≥65岁"];

for p = 1:length(period_suffixes)
    suffix = period_suffixes{p};
    fprintf('\n>>> Standardizing period and executing metadata mapping: [%s]\n', suffix);
    
    df_h_current = df_h_raw; 
    df_h_current.Selected_City_Beds_10k = NaN(height(df_h_current), 1);
    df_h_current.City_Beds_Source = repmat("Missing", height(df_h_current), 1);
    
    % Step 2.1: Year-Specific City Bed Selection (Dynamic priority matching)
    if strcmp(suffix, '2024_2025')
        % 2024-2025: Priority 2024, then trace back
        city_bed_cols = {'city_hospital_beds_2024_10k', 'city_beds_2024_10k', 'city_total_beds_2024_10k', ...
                         'city_hospital_beds_2023_10k', 'city_beds_2023_10k', 'city_total_beds_2023_10k', ...
                         'city_hospital_beds_2022_10k', 'city_beds_2022_10k', 'city_total_beds_2022_10k', ...
                         'city_hospital_beds_2021_10k', 'city_beds_2021_10k', 'city_total_beds_2021_10k', ...
                         'city_hospital_beds_2020_10k', 'city_beds_2020_10k', 'city_total_beds_2020_10k'};
    else
        % 2023-2024 & Overall: Priority 2023, trace back (ignore 2024)
        city_bed_cols = {'city_hospital_beds_2023_10k', 'city_beds_2023_10k', 'city_total_beds_2023_10k', ...
                         'city_hospital_beds_2022_10k', 'city_beds_2022_10k', 'city_total_beds_2022_10k', ...
                         'city_hospital_beds_2021_10k', 'city_beds_2021_10k', 'city_total_beds_2021_10k', ...
                         'city_hospital_beds_2020_10k', 'city_beds_2020_10k', 'city_total_beds_2020_10k'};
    end
    
    for i = 1:height(df_h_current)
        for c = 1:length(city_bed_cols)
            if ismember(city_bed_cols{c}, df_h_current.Properties.VariableNames)
                val = df_h_current.(city_bed_cols{c})(i);
                if ~isnan(val) && val > 0
                    df_h_current.Selected_City_Beds_10k(i) = val; 
                    df_h_current.City_Beds_Source(i) = string(city_bed_cols{c});
                    break; 
                end
            end
        end
    end
    
    % Step 2.2: Extract metadata including English name columns (e_city/e_province)
    h_meta = df_h_current(:, {'hospital_name', 'city', 'province', 'e_city', 'e_province', 'region_7', 'economy_4', ...
                              'hospital_total_beds', 'Selected_City_Beds_10k', 'City_Beds_Source', ...
                              'city_child_pop_10k', 'city_elder_pop_10k', 'city_pop'});
                          
    df_c = readtable(sprintf('data/b_cross_summary_%s.xlsx', suffix), 'VariableNamingRule', 'preserve');
    df_c.Age_Group = string(df_c.Age_Group);
    df_c.Hospital_Name = string(df_c.Hospital_Name);
    
    % Filter summary data to Whitelist and relevant age categories
    df_filtered = df_c(ismember(df_c.Hospital_Name, final_hosp_list) & ismember(df_c.Age_Group, target_ages_cn), :);
    df_merged = innerjoin(df_filtered, h_meta, 'LeftKeys', 'Hospital_Name', 'RightKeys', 'hospital_name');
    
    % Categorical Standardization: Overwrite original columns with English counterparts
    df_merged.province = string(df_merged.e_province);
    df_merged.city = string(df_merged.e_city);
    
    % Standardize Labels into English for publication
    df_merged.Age_Group = replace(string(df_merged.Age_Group), ["全年龄段(总计)", "<5岁", "≥65岁"], ["Overall", "<5", ">=65"]);
    df_merged.region_7 = replace(string(df_merged.region_7), ...
        ["华东", "华北", "华中", "华南", "西南", "西北", "东北"], ...
        ["East China", "North China", "Central China", "South China", "Southwest China", "Northwest China", "Northeast China"]);
    df_merged.economy_4 = replace(string(df_merged.economy_4), ...
        ["东部地区", "中部地区", "西部地区", "东北地区"], ...
        ["Eastern", "Central", "Western", "Northeastern"]);
    
    % Remove transitional English name columns and duplicate hospital name keys
    cols_to_remove = {'hospital_name', 'e_city', 'e_province'}; 
    actual_remove = intersect(df_merged.Properties.VariableNames, cols_to_remove);
    df_final = removevars(df_merged, actual_remove);
    
    % Export processed dataset
    output_filename = sprintf('data/c_data_input_%s.xlsx', suffix);
    writetable(df_final, output_filename);
    fprintf('  => Successfully exported standardized file: %s \n', output_filename);
end
disp('Metadata association and translation complete.');

%% ===================== 3. Geographic Distribution Report =====================
disp('3. Generating geographic coverage summary for whitelist hospitals...');
opts_info = detectImportOptions(h_info_path);
opts_info.VariableNamingRule = 'preserve';
hosp_info_table = readtable(h_info_path, opts_info);

% Match metadata for the current whitelist
all_hosp_names_in_dict = string(hosp_info_table.hospital_name);
is_in_whitelist = ismember(all_hosp_names_in_dict, string(final_hosp_list));
matched_info = hosp_info_table(is_in_whitelist, :);

unique_provinces = unique(strtrim(string(matched_info.province)));
unique_cities    = unique(strtrim(string(matched_info.city)));

unique_provinces = unique_provinces(~ismissing(unique_provinces) & unique_provinces ~= "");
unique_cities    = unique_cities(~ismissing(unique_cities) & unique_cities ~= "");

num_provinces = length(unique_provinces);
num_cities    = length(unique_cities);

fprintf('\n%s\n', repmat('=', 1, 60));
fprintf('SAMPLE DISTRIBUTION OVERVIEW:\n');
fprintf('  Final Whitelist Hospitals: %d\n', length(final_hosp_list));
fprintf('  Geographic Coverage: %d Provinces, %d Cities.\n', num_provinces, num_cities);
fprintf('%s\n\n', repmat('=', 1, 60));

fprintf('Provinces Covered:\n');
disp(strjoin(unique_provinces, ', ')); 
fprintf('%s\n\n', repmat('=', 1, 60));

%% ===================== 4. Baseline Analysis Data Panel =====================
disp('4. Extracting Core Baseline Statistics...');
baseline_file = 'data/c_data_input_overall_23to25.xlsx';

if isfile(baseline_file)
    df_base = readtable(baseline_file, 'VariableNamingRule', 'preserve');
    
    % Standard column name for distinct case counts
    case_col = 'Total_Infected_Distinct_Patients'; 
    
    if ismember(case_col, df_base.Properties.VariableNames)
        if ~isnumeric(df_base.(case_col))
            df_base.(case_col) = str2double(string(df_base.(case_col)));
        end
        
        % Aggregate counts for major categories
        total_cases = sum(df_base{string(df_base.Age_Group) == "Overall", case_col}, 'omitnan');
        child_cases = sum(df_base{string(df_base.Age_Group) == "<5", case_col}, 'omitnan');
        elder_cases = sum(df_base{string(df_base.Age_Group) == ">=65", case_col}, 'omitnan');
        
        child_pct = (child_cases / total_cases) * 100;
        elder_pct = (elder_cases / total_cases) * 100;
        
        % Formatted Data Panel for Manuscript use
        fprintf('\n%s\n', repmat('-', 1, 40));
        fprintf('BASELINE DATA PANEL (READY FOR PUBLICATION):\n');
        fprintf('%s\n', repmat('-', 1, 40));
        fprintf('  - Total Hospitals:   %d\n', length(final_hosp_list));
        fprintf('  - Total Provinces:   %d\n', num_provinces);
        fprintf('  - Total Cities:      %d\n', num_cities);
        fprintf('  - Total Case Count:  %d\n', total_cases);
        fprintf('  - <5Y Case Count:    %d (%.1f%%)\n', child_cases, child_pct);
        fprintf('  - >=65Y Case Count:  %d (%.1f%%)\n', elder_cases, elder_pct);
        fprintf('%s\n\n', repmat('-', 1, 40));
    else
        fprintf('\n️ Warning: Could not find column "%s" in %s.\n', case_col, baseline_file);
    end
else
    fprintf('\n Warning: Baseline file %s not found.\n\n', baseline_file);
end
