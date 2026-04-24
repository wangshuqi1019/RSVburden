clc; clear;
rng(10000); % Maintain consistency for reproducibility

% =========================================================================
% RSV Clinical Comparison: Pediatric vs. Elderly (Filtered Cohort 2023-2025)
%
% Goal: Perform statistical comparisons (Wilcoxon signed-rank tests) between 
% pediatric (<5Y) and elderly (>=65Y) clinical outcomes across cities.
% This analysis is restricted to the QC-passed (Filtered) city cohort.
%
% High-Level Steps:
% 1. Load incidence and proportion results from the 23-25 pooled Excel files.
% 2. Pair city-level data for children and elderly using inner joins.
% 3. Calculate median values, ratios, and P-values for significance testing.
% 4. Output a clean statistical summary to the Command Window.
% =========================================================================

%% ===================== 1. Configuration =====================
target_period = 'overall_23to25';
data_suffix = 'Filt_City';

fprintf('======================================================\n');
fprintf('>>> Clinical Comparison: Children vs. Elderly (Filtered) <<<\n');
fprintf('Analysis Period: %s\n', target_period);
fprintf('======================================================\n\n');

%% ===================== 2. Comparison A: Hospitalization Rate =====================
file_rate = sprintf('results/d_Rate_Results_%s.xlsx', target_period);

if isfile(file_rate)
    % Define sheet names for the filtered cohort
    c_sheet = sprintf('Child_%s', data_suffix);
    e_sheet = sprintf('Elder_%s', data_suffix);
    
    try
        C_Tab = readtable(file_rate, 'Sheet', c_sheet, 'VariableNamingRule', 'preserve');
        E_Tab = readtable(file_rate, 'Sheet', e_sheet, 'VariableNamingRule', 'preserve');
        
        % Align cities via inner join
        c_col = 'ChildHosp_Med';
        e_col = 'ElderHosp_Med';
        Comp_Hosp = prepare_paired_data(C_Tab, E_Tab, c_col, e_col, 'City');
        
        if height(Comp_Hosp) >= 2
            c_vals = Comp_Hosp.C_Val; 
            e_vals = Comp_Hosp.E_Val;
            
            med_c = median(c_vals);
            med_e = median(e_vals);
            p_val = signrank(c_vals, e_vals); % Wilcoxon signed-rank test
            ratio = med_c / med_e; 
            
            fprintf('--- COMPARISON A: HOSPITALIZATION RATE (FILTERED) ---\n');
            fprintf('  - Pediatric Median (<5Y): %.1f per 100k\n', med_c);
            fprintf('  - Elderly Median (>=65Y): %.1f per 100k\n', med_e);
            fprintf('  - Pediatric-to-Elderly Ratio: %.1f times\n', ratio);
            if p_val < 0.001
                fprintf('  - Significance: P < 0.001 (Highly Significant)\n\n');
            else
                fprintf('  - Significance: P = %.4f\n\n', p_val);
            end
        end
    catch
        warning('Filtered incidence sheets not found in %s.', file_rate);
    end
else
    warning('Incidence results file not found: %s', file_rate);
end

%% ===================== 3. Comparison B: Respiratory Support (Oxygen) =====================
file_prop = sprintf('results/e_Proportion_Results_%s.xlsx', target_period);

if isfile(file_prop)
    % Define sheet names
    c_sheet_p = sprintf('Child_%s', data_suffix);
    e_sheet_p = sprintf('Elder_%s', data_suffix);
    
    try
        C_Tab_P = readtable(file_prop, 'Sheet', c_sheet_p, 'VariableNamingRule', 'preserve');
        E_Tab_P = readtable(file_prop, 'Sheet', e_sheet_p, 'VariableNamingRule', 'preserve');
        
        % Align cities via inner join
        c_col_p = 'Child_OxToHosp_Med';
        e_col_p = 'Elder_OxToHosp_Med';
        Comp_Oxy = prepare_paired_data(C_Tab_P, E_Tab_P, c_col_p, e_col_p, 'City');
        
        if height(Comp_Oxy) >= 2
            c_vals_p = Comp_Oxy.C_Val; 
            e_vals_p = Comp_Oxy.E_Val;
            
            med_c_p = median(c_vals_p);
            med_e_p = median(e_vals_p);
            p_val_p = signrank(c_vals_p, e_vals_p);
            ratio_p = med_e_p / med_c_p; % Ratio of Elderly severity to Pediatric
            
            fprintf('--- COMPARISON B: OXYGEN SUPPORT PROPORTION (FILTERED) ---\n');
            fprintf('  - Pediatric Median (<5Y): %.1f%%\n', med_c_p * 100);
            fprintf('  - Elderly Median (>=65Y): %.1f%%\n', med_e_p * 100);
            fprintf('  - Elderly-to-Pediatric Ratio: %.1f times\n', ratio_p);
            if p_val_p < 0.001
                fprintf('  - Significance: P < 0.001 (Highly Significant)\n\n');
            else
                fprintf('  - Significance: P = %.4f\n\n', p_val_p);
            end
        end
    catch
        warning('Filtered proportion sheets not found in %s.', file_prop);
    end
else
    warning('Proportion results file not found: %s', file_prop);
end

disp('======================================================');
disp('✨ Analysis Complete! All filtered cohort comparisons printed.');
disp('======================================================');

%% ===================== Helper Functions =====================

function Comp_Valid = prepare_paired_data(TabC, TabE, colC, colE, keyCol)
    % Extracts and pairs data columns for children and elderly by city
    SubC = TabC(:, {keyCol, colC}); 
    SubC.Properties.VariableNames{colC} = 'C_Val';
    
    SubE = TabE(:, {keyCol, colE}); 
    SubE.Properties.VariableNames{colE} = 'E_Val';
    
    % Merge tables on the key column (City Name)
    Comp = innerjoin(SubC, SubE, 'Keys', keyCol);
    
    % Ensure only cities with valid, positive data points are included
    valid_mask = (Comp.C_Val > 0) & (Comp.E_Val > 0) & ...
                 ~isnan(Comp.C_Val) & ~isnan(Comp.E_Val);
    Comp_Valid = Comp(valid_mask, :);
end
