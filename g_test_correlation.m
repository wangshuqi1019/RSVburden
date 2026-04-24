clc; clear;
rng(10000); % Maintain consistency for reproducibility

% =========================================================================
% Surveillance Bias Correlation Analysis (Filtered Cohort: 2023-2025)
%
% Goal: Quantify the correlation between "Overall Testing Intensity" and 
% "Incidence Rates" for the pooled 2023-2025 period. This analysis is 
% restricted to cities that passed the quality control (QC) filtering.
% =========================================================================

%% ===================== 1. Configuration =====================
% Targeted analysis period and data suffix
target_period = 'overall_23to25'; 
disp_period = 'Overall 2023-2025 (Pooled)';
data_suffix = 'Filt_City'; 

fprintf('>>> Starting Surveillance Bias Statistical Analysis <<<\n');
fprintf(' [Analysis Scope]: %s\n', disp_period);

%% ===================== 2. Data Loading & Alignment =====================
% Construct File Paths
file_rate = sprintf('results/d_Rate_Results_%s.xlsx', target_period);
file_test = sprintf('results/f_TestRate_Results_%s.xlsx', target_period);

if ~isfile(file_rate) || ~isfile(file_test)
    error('Required results files for [%s] not found. Ensure steps D and F are complete.', target_period);
end

% Load Incidence Rate Data from Filtered Sheets
try
    C_Rate = readtable(file_rate, 'Sheet', ['Child_', data_suffix], 'VariableNamingRule', 'preserve');
    E_Rate = readtable(file_rate, 'Sheet', ['Elder_', data_suffix], 'VariableNamingRule', 'preserve');
catch
    error('Sheet names [%s] not found in %s.', ['Child_', data_suffix], file_rate);
end

% Load Testing Intensity Data
Test_DF = readtable(file_test, 'Sheet', 'City_Overall_TestRate', 'VariableNamingRule', 'preserve');
Test_Sub = Test_DF(:, {'City', 'Overall_Test_Rate'});

% Align cities via inner join
C_Data = innerjoin(C_Rate, Test_Sub, 'Keys', 'City');
E_Data = innerjoin(E_Rate, Test_Sub, 'Keys', 'City');

fprintf(' [%s] Alignment Complete: Pediatric (N=%d), Elderly (N=%d)\n', ...
    disp_period, height(C_Data), height(E_Data));

% Queue analysis tasks: [Data, Target_Y_Metric, Analysis_Label]
Metrics_To_Analyze = {
    C_Data, 'ChildOutp_Med', sprintf('[%s] Child: Outpatient', disp_period);
    C_Data, 'ChildHosp_Med', sprintf('[%s] Child: Hospitalization', disp_period);
    E_Data, 'ElderOutp_Med', sprintf('[%s] Elder: Outpatient', disp_period);
    E_Data, 'ElderHosp_Med', sprintf('[%s] Elder: Hospitalization', disp_period)
};

%% ===================== 3. Statistical Calculation & Reporting =====================
fprintf('\n%s\n', repmat('=', 1, 60));
fprintf('STATISTICAL CORRELATION RESULTS (FILTERED COHORT):\n');
fprintf('%s\n', repmat('=', 1, 60));

for m = 1:size(Metrics_To_Analyze, 1)
    df = Metrics_To_Analyze{m, 1};
    target_metric = Metrics_To_Analyze{m, 2};
    display_name = Metrics_To_Analyze{m, 3};
    
    % Extract valid data points
    x_raw = df.Overall_Test_Rate;
    y_raw = df.(target_metric);
    valid_idx = ~isnan(x_raw) & ~isnan(y_raw);
    
    x = x_raw(valid_idx);
    y = y_raw(valid_idx);
    
    if isempty(x) || length(x) < 3
        fprintf('\n--- %s: Insufficient data points (N=%d). Skipping.\n', display_name, length(x));
        continue;
    end
    
    % Calculate Correlation Coefficients
    [r_p, p_p] = corr(x, y, 'Type', 'Pearson');
    [r_s, p_s] = corr(x, y, 'Type', 'Spearman');
    
    % Fit Linear Model for R-squared
    mdl = fitlm(x, y);
    
    % Detailed Reporting
    fprintf('\n--- %s (N=%d) ---\n', display_name, length(x));
    fprintf('  Pearson r   : %.3f (p = %.4f)\n', r_p, p_p);
    fprintf('  Spearman rho: %.3f (p = %.4f)\n', r_s, p_s);
    fprintf('  R-squared   : %.3f\n', mdl.Rsquared.Ordinary);
    
    % Conclusion logic
    if p_p > 0.05
        fprintf('  >> Conclusion: No significant detection bias observed.\n');
    else
        fprintf('  >> WARNING: Significant positive correlation detected.\n');
        fprintf('     (Reported rates are potentially influenced by testing intensity).\n');
    end
end

disp('==================================================');
disp('2023-2025 Surveillance Bias Analysis complete.');
