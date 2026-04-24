clc; clear;
rng(10000); % Maintain consistency for reproducibility

% =========================================================================
% Population Testing Intensity Estimation Pipeline
%
% Goal: Estimate the RSV testing intensity (Tests per 100,000 population) 
% by extrapolating hospital-level testing volumes to city-wide scales 
% using bed capacity as a scaling factor.
% =========================================================================

%% ===================== 1. User Configuration =====================
periods = {'2023_2024', '2024_2025'};

if ~exist('results', 'dir'), mkdir('results'); end

Cols.CityName = 'city';
Cols.Prov = 'province';
Cols.Econ = 'economy_4';
Cols.AgeGroup = 'Age_Group';
Cols.TestNum = 'Annualized_Tested_Patients'; 
Cols.HospBeds = 'hospital_total_beds';
Cols.CityBedTotal = 'Selected_City_Beds_10k';
Cols.TotalPop = 'city_pop'; % Population count (individuals)

%% ===================== 2. Annual Processing Loop =====================
for p = 1:length(periods)
    current_period = periods{p};
    
    input_filename = sprintf('data/c_data_input_%s.xlsx', current_period);
    out_excel      = sprintf('results/f_TestRate_Results_%s.xlsx', current_period);
    
    fprintf('\n%s\n', repmat('=', 1, 75));
    fprintf('>>> Calculating Testing Intensity for Period: [%s]\n', current_period);
    
    if ~isfile(input_filename)
        fprintf('  ! File not found: %s. Skipping.\n', input_filename);
        continue; 
    end
    
    raw_data = readtable(input_filename, 'VariableNamingRule', 'preserve');
    
    % 1. Filter for the "Overall" age group
    overall_mask = (strtrim(string(raw_data.(Cols.AgeGroup))) == "Overall");
    df_overall = raw_data(overall_mask, :);
    
    % 2. City-level Aggregation
    City_Agg = groupsummary(df_overall, Cols.CityName, {'sum', 'mean'}, ...
        {Cols.TestNum, Cols.HospBeds, Cols.CityBedTotal, Cols.TotalPop});
    
    % 3. Mathematical Extrapolation
    sum_tests = City_Agg.(['sum_', Cols.TestNum]);           % Total tests in sampled hospitals
    sum_beds  = City_Agg.(['sum_', Cols.HospBeds]);           % Total beds in sampled hospitals
    city_beds = City_Agg.(['mean_', Cols.CityBedTotal]) * 10000; % Scale city beds from 10k to unit
    
    % Formula: Estimated City Tests = (Sample Tests / Sample Beds) * Total City Beds
    Est_City_Tests = (sum_tests ./ sum_beds) .* city_beds;
    City_Target_Pop = City_Agg.(['mean_', Cols.TotalPop]); 
    
    % 4. Construct Output Table
    All_City_Test = table();
    All_City_Test.City = City_Agg.(Cols.CityName);
    
    % Link Geographic Metadata
    [~, unq_idx] = unique(df_overall.(Cols.CityName), 'stable');
    Geo_Meta = df_overall(unq_idx, {Cols.CityName, Cols.Prov, Cols.Econ});
    All_City_Test = innerjoin(All_City_Test, Geo_Meta, 'LeftKeys', 'City', 'RightKeys', Cols.CityName);
    
    All_City_Test.Est_Total_Tests = Est_City_Tests;
    All_City_Test.Target_Population = City_Target_Pop;
    
    % Calculate Intensity Rate (Per 100,000 population)
    All_City_Test.Overall_Test_Rate = (Est_City_Tests ./ City_Target_Pop) * 100000;
    
    % 5. Categorical Sorting
    econ_map = dictionary(["Eastern", "Central", "Western", "Northeastern"], [1, 2, 3, 4]);
    All_City_Test.EconLabel = arrayfun(@(x) econ_map(x), string(All_City_Test.(Cols.Econ)));
    All_City_Test = sortrows(All_City_Test, {'EconLabel', Cols.Prov, 'City'});
    
    % 6. Province Aggregation (Sum of absolute values)
    Prov_Agg = groupsummary(All_City_Test, {Cols.Prov, 'EconLabel'}, 'sum', {'Est_Total_Tests', 'Target_Population'});
    All_Prov_Test = table();
    All_Prov_Test.Province = Prov_Agg.(Cols.Prov);
    All_Prov_Test.EconLabel = Prov_Agg.EconLabel;
    All_Prov_Test.Est_Total_Tests = Prov_Agg.sum_Est_Total_Tests;
    All_Prov_Test.Target_Population = Prov_Agg.sum_Target_Population;
    
    % Recalculate Provincial Rate
    All_Prov_Test.Overall_Test_Rate = (Prov_Agg.sum_Est_Total_Tests ./ Prov_Agg.sum_Target_Population) * 100000;
    All_Prov_Test = sortrows(All_Prov_Test, {'EconLabel', 'Province'});

    % 7. Export to Excel
    if isfile(out_excel), delete(out_excel); end
    writetable(All_City_Test, out_excel, 'Sheet', 'City_Overall_TestRate');
    writetable(All_Prov_Test, out_excel, 'Sheet', 'Prov_Overall_TestRate');
    
    fprintf('  -> Successfully exported: %s\n', out_excel);
end

fprintf('\nTesting intensity calculations for annual periods complete.\n');

%% ===================== 3. Multi-year Pooled Smoothing (overall_23to25) =====================
fprintf('\n%s\n', repmat('-', 75));
fprintf('>>> Initiating Bi-annual Smoothing: [overall_23to25] <<<\n');

pooled_period = 'overall_23to25';
file1 = sprintf('results/f_TestRate_Results_%s.xlsx', periods{1});
file2 = sprintf('results/f_TestRate_Results_%s.xlsx', periods{2});
file_out_exc = sprintf('results/f_TestRate_Results_%s.xlsx', pooled_period);

if isfile(file1) && isfile(file2)
    % --- 1. City-level Multi-year Pooling ---
    T1_City = readtable(file1, 'Sheet', 'City_Overall_TestRate', 'VariableNamingRule', 'preserve');
    T2_City = readtable(file2, 'Sheet', 'City_Overall_TestRate', 'VariableNamingRule', 'preserve');
    T_City_Stacked = [T1_City; T2_City];
    
    % Rule: Sum testing volume, Average the population size
    City_Pooled_Agg = groupsummary(T_City_Stacked, 'City', {'sum', 'mean'}, {'Est_Total_Tests', 'Target_Population'});
    
    Pooled_City_Test = table();
    Pooled_City_Test.City = City_Pooled_Agg.City;
    
    % Restore Geographic Metadata
    [~, unq_idx] = unique(T_City_Stacked.City, 'stable');
    meta_table = T_City_Stacked(unq_idx, {'City', 'province', 'EconLabel'});
    meta_table.Properties.VariableNames{'province'} = 'Province';
    Pooled_City_Test = innerjoin(Pooled_City_Test, meta_table, 'Keys', 'City');
    
    Pooled_City_Test.Est_Total_Tests = City_Pooled_Agg.sum_Est_Total_Tests;
    Pooled_City_Test.Target_Population = City_Pooled_Agg.mean_Target_Population; 
    
    % Formula: Smoothed Rate = ((2-Year Total Tests / 2) / Mean Population) * 100,000
    Pooled_City_Test.Overall_Test_Rate = ((Pooled_City_Test.Est_Total_Tests / 2) ./ Pooled_City_Test.Target_Population) * 100000;
    Pooled_City_Test = sortrows(Pooled_City_Test, {'EconLabel', 'Province', 'City'});
    
    % --- 2. Province-level Multi-year Pooling ---
    % Aggregate estimated tests and mean populations across all cities in the province
    Prov_Pooled_Agg = groupsummary(Pooled_City_Test, {'Province', 'EconLabel'}, 'sum', {'Est_Total_Tests', 'Target_Population'});
    
    Pooled_Prov_Test = table();
    Pooled_Prov_Test.Province = Prov_Pooled_Agg.Province;
    Pooled_Prov_Test.EconLabel = Prov_Pooled_Agg.EconLabel;
    Pooled_Prov_Test.Est_Total_Tests = Prov_Pooled_Agg.sum_Est_Total_Tests;
    Pooled_Prov_Test.Target_Population = Prov_Pooled_Agg.sum_Target_Population;
    
    % Smoothed Provincial Rate
    Pooled_Prov_Test.Overall_Test_Rate = ((Pooled_Prov_Test.Est_Total_Tests / 2) ./ Pooled_Prov_Test.Target_Population) * 100000;
    Pooled_Prov_Test = sortrows(Pooled_Prov_Test, {'EconLabel', 'Province'});
    
    % --- 3. Save Pooled Results ---
    if isfile(file_out_exc), delete(file_out_exc); end
    writetable(Pooled_City_Test, file_out_exc, 'Sheet', 'City_Overall_TestRate');
    writetable(Pooled_Prov_Test, file_out_exc, 'Sheet', 'Prov_Overall_TestRate');
    
    fprintf('  -> Pooled testing intensity baseline constructed.\n');
    fprintf('  -> Bi-annual (23-25) result exported to: %s\n', file_out_exc);
else
    fprintf('  ! Warning: Missing annual files (23-24 or 24-25). Skipping multi-year pooling.\n');
end

disp('=========================================================================');
disp('Processing complete for all testing intensity pipelines.');
